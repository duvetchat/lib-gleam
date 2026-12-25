// The page the browser test drives: the package as an app has it, bundled by Vite.
import * as libduvet from "libduvet";

declare global {
  interface Window {
    libduvet: typeof libduvet;
  }
}

window.libduvet = libduvet;
