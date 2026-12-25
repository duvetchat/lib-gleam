// Voice and call signalling over the gateway, the counterpart of
// `libduvet/gateway/webrtc` and `voice_states`: the same messages and the same rules,
// written for the event loop as `gateway.ts` is. The media stays the app's.
import type { GatewayClient, GatewayManager } from "./gateway.js";
import type {
  CallOngoingEvent,
  GatewayEventPayload,
  GatewayReadyActiveCall,
  GatewaySpaceCreatePayload,
  VoiceStateEvent,
} from "./generated.js";

/** A user's voice state in a Space's voice room, or in a conversation's call (then `roomId` is the conversation's ID). */
export interface VoiceParticipant {
  userId: string;
  roomId: string;
  muted: boolean;
  deafened: boolean;
  screenSharing: boolean;
  /** Their camera is on. */
  camera: boolean;
  /** The state's version. */
  version: number;
  /** Whose screen share they're watching, by user ID: none when nobody's. */
  watching: string[];
  /**
   * A moderator muted or deafened them in the Space's voice rooms, which their own VOICE_SYNC
   * doesn't lift: `muted` and `deafened` are true meanwhile. Never in a call.
   */
  serverMuted: boolean;
  serverDeafened: boolean;
}

/**
 * Who's in voice in every room and call a session knows of, kept as the gateway reports it.
 * Updates can arrive out of order: each carries a version that grows with every change, and
 * one older than what's known is dropped.
 */
export class VoiceStates {
  private readonly byRoom = new Map<string, Map<string, VoiceParticipant>>();
  /** Kept for those who left too, so a late "joined" can't bring them back. */
  private readonly versions = new Map<string, number>();
  /** Whose Space each room is, for a SPACE_DELETE, which names only the Space. */
  private readonly spaceOf = new Map<string, string>();

  /** Everyone in voice, by room (or call) ID, then by user ID. */
  get rooms(): ReadonlyMap<string, ReadonlyMap<string, VoiceParticipant>> {
    return this.byRoom;
  }

  /** Who's in `roomId`: none when nobody is. */
  participantsIn(roomId: string): VoiceParticipant[] {
    return [...(this.byRoom.get(roomId)?.values() ?? [])];
  }

  /** READY: a new session, so what was known is dropped, and READY's calls are taken. */
  reset(calls: readonly GatewayReadyActiveCall[] = []): void {
    this.byRoom.clear();
    this.versions.clear();
    this.spaceOf.clear();
    for (const call of calls) this.call(call);
  }

  /** SPACE_CREATE: the Space's voice rooms as the gateway has them now replace what was known of them. */
  space(payload: GatewaySpaceCreatePayload): void {
    for (const roomId of Object.keys(payload.rooms)) {
      this.byRoom.delete(roomId);
      this.spaceOf.set(roomId, payload.space.id);
    }
    for (const state of payload.voiceStates ?? []) this.put(state);
  }

  /** CALL_ONGOING: who is in the call's voice as the gateway has it now replaces what was known of it. */
  ongoing(call: CallOngoingEvent): void {
    this.call(call);
  }

  /** A room that's gone, or a call that ended: the gateway sends no update for the people who were in it. */
  forget(roomId: string): void {
    this.byRoom.delete(roomId);
  }

  /** ROOM_CREATE: a room of `spaceId`'s that no SPACE_CREATE had. */
  roomCreated(roomId: string, spaceId: string): void {
    this.spaceOf.set(roomId, spaceId);
  }

  /**
   * SPACE_DELETE: a Space deleted, or one the user is no longer in. The gateway sends no
   * update for the people in its rooms' voice.
   */
  forgetSpace(spaceId: string): void {
    for (const roomId of [...this.byRoom.keys()]) {
      if (this.spaceOf.get(roomId) === spaceId) this.byRoom.delete(roomId);
    }
  }

  /** VOICE_STATE_UPDATE: answers whether it applied, false for one that came after a newer one. */
  apply(update: VoiceStateEvent): boolean {
    if (!this.isFresh(update)) return false;
    if (update.joined) {
      this.put(update);
      return true;
    }
    this.versions.set(key(update), update.version);
    const users = this.byRoom.get(update.roomId);
    users?.delete(update.userId);
    if (users?.size === 0) this.byRoom.delete(update.roomId);
    return true;
  }

  private call({ conversationId, voiceStates }: GatewayReadyActiveCall | CallOngoingEvent): void {
    this.byRoom.delete(conversationId);
    for (const state of voiceStates ?? []) {
      this.put({ ...state, roomId: conversationId, serverMuted: false, serverDeafened: false });
    }
  }

  private isFresh(state: Pick<VoiceParticipant, "roomId" | "userId" | "version">): boolean {
    return state.version >= (this.versions.get(key(state)) ?? state.version);
  }

  private put(state: VoiceParticipant): void {
    if (!this.isFresh(state)) return;
    this.versions.set(key(state), state.version);
    let users = this.byRoom.get(state.roomId);
    if (!users) this.byRoom.set(state.roomId, (users = new Map()));
    users.set(state.userId, {
      userId: state.userId,
      roomId: state.roomId,
      muted: state.muted,
      deafened: state.deafened,
      screenSharing: state.screenSharing,
      camera: state.camera,
      version: state.version,
      watching: state.watching,
      serverMuted: state.serverMuted,
      serverDeafened: state.serverDeafened,
    });
  }
}

function key(state: { roomId: string; userId: string }): string {
  return `${state.roomId}:${state.userId}`;
}

/** An SDP offer or answer: an `RTCSessionDescription` is one, and so is its init. */
export interface Description {
  type: string;
  sdp?: string;
}

/** An ICE candidate: an `RTCIceCandidate` is one, and so is its init. */
export interface Candidate {
  candidate?: string;
  sdpMid?: string | null;
  sdpMLineIndex?: number | null;
  usernameFragment?: string | null;
}

/** The client's whole voice state in a room: one left out would turn that off, so none can be. */
export interface VoiceSync {
  muted: boolean;
  deafened: boolean;
  screenSharing: boolean;
  camera: boolean;
  /** The client takes no video. */
  videoOff: boolean;
  /**
   * Whose screen share the user watches there, by user ID, in the order they opened them: the
   * gateway keeps 25 at most, without repeats or the user's own ID.
   */
  watching: readonly string[];
}

/**
 * Voice and call signalling over the gateway: the typed messages a client sends to be in a
 * Space's voice room or a conversation's call, and to negotiate its peer connection with the
 * gateway. Each answers whether its message went out on an open socket. The gateway's answers
 * are its `event`s: VoiceJoinedPayloadEvent, WebRTCRenegotiateEvent, the calls' and the rest.
 *
 * Make it before the app listens to the gateway, and `voiceStates` already has what an event
 * said when the app hears it.
 */
export class WebRTCController {
  /** Who's in voice where, as the gateway reports it. */
  readonly voiceStates = new VoiceStates();
  private readonly listeners = new Set<(update: VoiceStateEvent) => void>();
  private readonly stop: () => void;

  constructor(private readonly gateway: GatewayClient | GatewayManager) {
    this.stop = gateway.on("event", (payload) => this.handle(payload));
  }

  /**
   * Hears the VOICE_STATE_UPDATEs that changed `voiceStates`, which has them by then; late
   * ones are left out. Answers how to stop.
   */
  onVoiceStateUpdate(listener: (update: VoiceStateEvent) => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  /** The number of the socket open now, or null while none is: see `GatewayClient.connection`. */
  get connection(): number | null {
    return this.gateway.connection;
  }

  /** How long the gateway had said nothing when the last READY came, in milliseconds. */
  get silenceBeforeReady(): number {
    return this.gateway.silenceBeforeReady;
  }

  /** Stops following the gateway. */
  dispose(): void {
    this.stop();
    this.listeners.clear();
  }

  /**
   * VOICE_JOIN: joins `roomId` (a voice room, or a call's conversation) with the peer
   * connection's `offer`. `tracks` tags the transceivers that send a camera, by mid.
   */
  joinVoice(
    roomId: string,
    offer: Description,
    options: { tracks?: Readonly<Record<string, string>>; videoOff?: boolean } = {},
  ): boolean {
    return this.gateway.send("VOICE_JOIN", {
      room_id: roomId,
      offer: description(offer),
      ...tagged(options.tracks),
      video_off: options.videoOff ?? false,
    });
  }

  /** VOICE_LEAVE: leaves `roomId`'s voice. */
  leaveVoice(roomId: string): boolean {
    return this.gateway.send("VOICE_LEAVE", { room_id: roomId });
  }

  /** VOICE_SYNC: the client's whole voice state in `roomId`. */
  syncVoice(roomId: string, state: VoiceSync): boolean {
    return this.gateway.send("VOICE_SYNC", {
      room_id: roomId,
      muted: state.muted,
      deafened: state.deafened,
      screen_sharing: state.screenSharing,
      camera: state.camera,
      video_off: state.videoOff,
      watching: state.watching,
    });
  }

  /** WEBRTC_ICE_CANDIDATE: one of the peer connection's ICE candidates. */
  sendIceCandidate(roomId: string, candidate: Candidate): boolean {
    return this.gateway.send("WEBRTC_ICE_CANDIDATE", {
      room_id: roomId,
      candidate: {
        candidate: candidate.candidate ?? "",
        sdpMid: candidate.sdpMid ?? undefined,
        sdpMLineIndex: candidate.sdpMLineIndex ?? undefined,
        usernameFragment: candidate.usernameFragment ?? undefined,
      },
    });
  }

  /** WEBRTC_ANSWER: the answer to the gateway's offer. */
  sendAnswer(roomId: string, answer: Description): boolean {
    return this.gateway.send("WEBRTC_ANSWER", { room_id: roomId, answer: description(answer) });
  }

  /**
   * WEBRTC_RENEGOTIATE_OFFER: the client's own renegotiation; the gateway answers with
   * WEBRTC_RENEGOTIATE_ANSWER.
   */
  sendRenegotiateOffer(roomId: string, offer: Description, tracks?: Readonly<Record<string, string>>): boolean {
    return this.gateway.send("WEBRTC_RENEGOTIATE_OFFER", {
      room_id: roomId,
      offer: description(offer),
      ...tagged(tracks),
    });
  }

  /** CALL_INITIATE: rings `memberIds` with CALL_INCOMING. */
  initiateCall(conversationId: string, memberIds: readonly string[]): boolean {
    return this.gateway.send("CALL_INITIATE", { conversation_id: conversationId, member_ids: memberIds });
  }

  /** CALL_ACCEPT: answers a call. */
  acceptCall(conversationId: string): boolean {
    return this.gateway.send("CALL_ACCEPT", { conversation_id: conversationId });
  }

  /** CALL_DECLINE: turns a call down on all of the user's devices. */
  declineCall(conversationId: string): boolean {
    return this.gateway.send("CALL_DECLINE", { conversation_id: conversationId });
  }

  /** CALL_CANCEL: ends the call for everyone. */
  cancelCall(conversationId: string): boolean {
    return this.gateway.send("CALL_CANCEL", { conversation_id: conversationId });
  }

  /** CALL_LEAVE: leaves a call's voice; the call ends when nobody's left. */
  leaveCall(conversationId: string): boolean {
    return this.gateway.send("CALL_LEAVE", { conversation_id: conversationId });
  }

  private handle(payload: GatewayEventPayload): void {
    switch (payload.tag) {
      case "ReadyEvent":
        this.voiceStates.reset(payload.data.activeCalls ?? []);
        break;
      case "SpaceCreateEvent":
        this.voiceStates.space(payload.data);
        break;
      case "VoiceStateUpdatedEvent":
        if (this.voiceStates.apply(payload.data)) this.tell(payload.data);
        break;
      case "CallOngoingPayloadEvent":
        this.voiceStates.ongoing(payload.data);
        break;
      case "CallEndedPayloadEvent":
        this.voiceStates.forget(payload.data.conversationId);
        break;
      case "RoomCreateEvent":
        if (payload.data.spaceId !== null) this.voiceStates.roomCreated(payload.data.id, payload.data.spaceId);
        break;
      case "RoomDeletedEvent":
        this.voiceStates.forget(payload.data.id);
        break;
      case "SpaceDeletedEvent":
        this.voiceStates.forgetSpace(payload.data.id);
        break;
    }
  }

  private tell(update: VoiceStateEvent): void {
    for (const listener of this.listeners) {
      // One listener's failure mustn't keep the update from the others.
      try {
        listener(update);
      } catch (cause) {
        console.error("[libduvet] a voice listener threw:", cause);
      }
    }
  }
}

function description(from: Description): { type: string; sdp: string } {
  return { type: from.type, sdp: from.sdp ?? "" };
}

function tagged(tracks: Readonly<Record<string, string>> | undefined): { tracks?: Readonly<Record<string, string>> } {
  return tracks && Object.keys(tracks).length > 0 ? { tracks } : {};
}
