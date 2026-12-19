import { useStdout } from "ink";
import { useEffect, useState } from "react";

/**
 * Rows App draws above every tab's content: title, meta line, separator,
 * tab bar and one blank line. The Overview's timing line is the Overview's
 * own to count, because no other tab shows it.
 */
export const FRAME_ROWS = 5;

/** A list never shrinks below this, even in a tiny terminal — scrolling five rows still beats none. */
export const MIN_LIST_ROWS = 5;

/** What a terminal that does not say (a pipe, a test) is assumed to be. */
const DEFAULT_ROWS = 24;

/** What a terminal that does not say is assumed to be wide (ink-testing-library's own width). */
const DEFAULT_COLUMNS = 100;

/**
 * The terminal's width in columns, kept current as the terminal is resized.
 * Ink itself lays the screen out again on a resize without rendering React,
 * so anything that measures or picks its content by width needs this to hear
 * about it (ScrollView's row count, the compact tab bar).
 */
export function useTerminalColumns(): number {
  const { stdout } = useStdout();
  const [columns, setColumns] = useState(() => stdout.columns ?? DEFAULT_COLUMNS);

  useEffect(() => {
    const update = () => setColumns(stdout.columns ?? DEFAULT_COLUMNS);
    update();
    stdout.on("resize", update);
    return () => {
      stdout.off("resize", update);
    };
  }, [stdout]);

  return columns;
}

/** The terminal's height in rows, kept current as the terminal is resized. */
export function useTerminalRows(): number {
  const { stdout } = useStdout();
  const [rows, setRows] = useState(() => stdout.rows ?? DEFAULT_ROWS);

  useEffect(() => {
    const update = () => setRows(stdout.rows ?? DEFAULT_ROWS);
    update();
    stdout.on("resize", update);
    return () => {
      stdout.off("resize", update);
    };
  }, [stdout]);

  return rows;
}

/**
 * How many list rows fit: the terminal height, less the one row Ink needs
 * to stay out of full-screen redraws, the frame above the view, and the
 * `reserved` rows the view itself draws around its list.
 */
export function useListRows(reserved: number, frame = FRAME_ROWS): number {
  const rows = useTerminalRows();
  return Math.max(MIN_LIST_ROWS, rows - 1 - frame - reserved);
}

/** First visible index of a list of `total` rows that keeps `selected` centred where it can. */
export function windowStart(selected: number, total: number, visible: number): number {
  return Math.min(Math.max(0, selected - Math.floor(visible / 2)), Math.max(0, total - visible));
}
