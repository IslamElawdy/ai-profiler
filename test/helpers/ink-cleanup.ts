/**
 * Unmounts every Ink app a test rendered, once the test is done.
 *
 * ink-testing-library never unmounts on its own, so an app rendered by one
 * test stays live for the rest of the file: its effects and re-renders keep
 * running on the shared event loop. A test after a heavy one (a 900-turn
 * sparkline) then found its own first frames not drawn yet, and failed
 * depending on test order.
 */
import { cleanup } from "ink-testing-library";
import { afterEach } from "vitest";

afterEach(cleanup);
