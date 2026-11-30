// The JavaScript side of duvet_answer_ffi.erl: what a model's decoder throws
// on an answer that doesn't read becomes the caller's failure.
import { Error as GleamError, Ok } from "./gleam.mjs";

export function rescue(read) {
  try {
    return new Ok(read());
  } catch (cause) {
    return new GleamError(cause instanceof Error ? cause.message : String(cause));
  }
}
