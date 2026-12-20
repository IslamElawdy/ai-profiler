import { setFlagsFromString } from "node:v8";
import { runInNewContext } from "node:vm";

/**
 * V8's full garbage collection, or nothing where it cannot be had. Node only
 * collects once its heap grows toward a limit sized for servers, so the
 * garbage of one burst of parsing (the first read of every transcript, a
 * session profile) would otherwise stay resident for the whole run: about
 * 300 MB for a day of busy sessions, against 40 MB actually in use.
 */
const fullCollection: (() => void) | undefined = (() => {
  try {
    setFlagsFromString("--expose-gc");
    const gc: unknown = runInNewContext("gc");
    return typeof gc === "function" ? (gc as () => void) : undefined;
  } catch {
    return undefined;
  }
})();

/** Returns memory a burst of work left behind to the system. */
export function releaseMemory(): void {
  fullCollection?.();
}
