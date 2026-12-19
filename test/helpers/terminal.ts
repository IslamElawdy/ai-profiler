/**
 * Test-only: gives ink-testing-library's fake stdout a terminal size.
 *
 * Its stdout reports 100 columns and no rows at all, so a test that cares
 * about height (or about 80-column wrapping) sets both here. Emitting
 * "resize" afterwards is what a real terminal does when it changes size, so
 * Ink re-renders and `useTerminalRows` picks up the new height.
 */
export function setTerminalSize(stdout: unknown, size: { columns?: number; rows?: number }): void {
  const target = stdout as { emit: (event: string) => boolean };
  if (size.columns !== undefined) {
    Object.defineProperty(target, "columns", { value: size.columns, configurable: true });
  }
  if (size.rows !== undefined) {
    Object.defineProperty(target, "rows", { value: size.rows, configurable: true });
  }
  target.emit("resize");
}
