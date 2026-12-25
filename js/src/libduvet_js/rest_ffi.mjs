import { BitArray, Error as GleamError, Ok, toList } from "../gleam.mjs";
import { Response } from "../../libduvet/libduvet/http/transport.mjs";
import { Network, TimedOut } from "../../libduvet/libduvet/http/send.mjs";
import { Some } from "../../gleam_stdlib/gleam/option.mjs";

export const new_cell = (value) => ({ value });
export const get_cell = (cell) => cell.value;
export const set_cell = (cell, value) => {
  cell.value = value;
  return undefined;
};

function joined(parts) {
  const out = new Uint8Array(parts.reduce((sum, part) => sum + part.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

// An answer's bytes, each chunk as it comes. Not `for await`: WebKit iterates
// a stream since Safari 27 alone, and a macOS app has the system's.
async function received(response, onChunk) {
  const chunks = [];
  const reader = response.body?.getReader();
  for (let read = await reader?.read(); read && !read.done; read = await reader.read()) {
    chunks.push(read.value);
    onChunk(read.value);
  }
  return new BitArray(joined(chunks));
}

// One exchange. As on the BEAM, the timeout is idle time: what goes up, where
// that's known, and each chunk of the answer restart it.
export async function exchange(method, url, headers, pieces, timeoutMs, onProgress) {
  const body = joined([...pieces].map((piece) => piece.rawBuffer));
  const progress = onProgress instanceof Some ? onProgress[0] : () => {};
  if (body.length > 0 && typeof XMLHttpRequest === "function") {
    return uploaded(method, url, headers, body, timeoutMs, progress);
  }
  const abort = new AbortController();
  let timer;
  const restart = (ms) => {
    clearTimeout(timer);
    timer = setTimeout(() => abort.abort(), ms);
  };
  try {
    // fetch says only that the whole body went, so an upload gets the time it
    // takes at 128 KB a second too.
    restart(timeoutMs + body.length / 128);
    const response = await fetch(url, {
      method,
      headers: [...headers].map(([name, value]) => [name, value]),
      body: body.length > 0 ? body : undefined,
      signal: abort.signal,
    });
    if (body.length > 0) progress(body.length, body.length);
    restart(timeoutMs);
    const bytes = await received(response, () => restart(timeoutMs));
    return new Ok(new Response(response.status, toList([...response.headers.entries()]), bytes));
  } catch (cause) {
    if (abort.signal.aborted) {
      return new GleamError(new TimedOut(method, new URL(url).pathname, timeoutMs));
    }
    return new GleamError(new Network(cause instanceof Error ? cause.message : String(cause)));
  } finally {
    clearTimeout(timer);
  }
}

// An exchange with a body in a browser, whose XMLHttpRequest says how much of
// it went up.
function uploaded(method, url, headers, body, timeoutMs, progress) {
  const request = new XMLHttpRequest();
  let timer;
  return new Promise((resolve) => {
    const restart = () => {
      clearTimeout(timer);
      timer = setTimeout(() => {
        resolve(new GleamError(new TimedOut(method, new URL(url).pathname, timeoutMs)));
        request.abort();
      }, timeoutMs);
    };
    let sent = 0;
    const wentUp = ({ loaded }) => {
      restart();
      if (loaded > sent) progress((sent = loaded), body.length);
    };
    request.upload.onprogress = wentUp;
    request.upload.onload = wentUp;
    request.onprogress = restart;
    request.onerror = () => resolve(new GleamError(new Network("the request failed")));
    request.onload = () => {
      const lines = request.getAllResponseHeaders().split("\r\n").filter((line) => line !== "");
      const answer = lines.map((line) => {
        const colon = line.indexOf(":");
        return [line.slice(0, colon), line.slice(colon + 1).trim()];
      });
      resolve(new Ok(new Response(request.status, toList(answer), new BitArray(new Uint8Array(request.response)))));
    };
    request.open(method, url);
    request.responseType = "arraybuffer";
    for (const [name, value] of headers) {
      // The browser says the body's length itself, and warns about anyone else's.
      if (name.toLowerCase() !== "content-length") request.setRequestHeader(name, value);
    }
    restart();
    request.send(body);
  })
    .catch((cause) => new GleamError(new Network(cause instanceof Error ? cause.message : String(cause))))
    .finally(() => clearTimeout(timer));
}

// A signed URL's file, with none of the app's headers: as on the BEAM, the
// timeout is idle time, and onReceive hears the bytes received so far and the
// answer's length, -1 when it doesn't say, after each chunk.
export async function download(url, timeoutMs, onReceive) {
  const abort = new AbortController();
  let timer;
  const restart = () => {
    clearTimeout(timer);
    timer = setTimeout(() => abort.abort(), timeoutMs);
  };
  try {
    restart();
    const response = await fetch(url, { method: "GET", signal: abort.signal });
    const said = Number.parseInt(response.headers.get("content-length") ?? "", 10);
    const length = Number.isNaN(said) ? -1 : said;
    let total = 0;
    const bytes = await received(response, (chunk) => {
      restart();
      total += chunk.length;
      if (onReceive instanceof Some) onReceive[0](total, length);
    });
    return new Ok(new Response(response.status, toList([...response.headers.entries()]), bytes));
  } catch (cause) {
    if (abort.signal.aborted) {
      return new GleamError(new TimedOut("GET", new URL(url).pathname, timeoutMs));
    }
    return new GleamError(new Network(cause instanceof Error ? cause.message : String(cause)));
  } finally {
    clearTimeout(timer);
  }
}
