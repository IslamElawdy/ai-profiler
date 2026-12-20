import { closeSync, fstatSync, openSync, readSync } from "node:fs";

const CHUNK_BYTES = 1024 * 1024;

/**
 * One read buffer for every tail: a fresh large buffer per chunk is freed
 * memory the allocator keeps (66 MB of it after a day's first read). Nothing
 * read into it outlives a chunk: lines are copied out as strings, and a
 * trailing partial line into `pending`.
 */
let sharedScratch: Buffer | undefined;

/**
 * Follows an append-only JSONL file: each `read()` returns only the complete
 * lines written since the previous one. A trailing half-written line is held
 * back until its newline lands, and bytes — not strings — are buffered so a
 * multi-byte character split across two writes survives intact.
 *
 * A file that shrank was rewritten, so it is read again from the start.
 *
 * A new file is read in chunks: a 100 MB transcript as one array of lines
 * (and then of parsed records) took the collector past 700 MB, which Node
 * then kept.
 */
export class LineTail {
  private offset = 0;
  private pending: Buffer = Buffer.alloc(0);

  constructor(
    readonly path: string,
    private readonly chunkBytes = CHUNK_BYTES,
  ) {}

  /** Complete new lines, or an empty array when the file is gone or unchanged. */
  read(): string[] {
    const lines: string[] = [];
    this.readBatches((batch) => lines.push(...batch));
    return lines;
  }

  /**
   * The complete new lines, handed to `onBatch` one chunk at a time so the
   * caller can process and drop each before the next is read. Batches are
   * never empty.
   */
  readBatches(onBatch: (lines: string[]) => void): void {
    let fd: number;
    try {
      fd = openSync(this.path, "r");
    } catch {
      return;
    }

    try {
      const size = fstatSync(fd).size;
      if (size < this.offset) {
        this.offset = 0;
        this.pending = Buffer.alloc(0);
      }

      if (this.offset >= size) return;
      const scratch =
        this.chunkBytes === CHUNK_BYTES
          ? (sharedScratch ??= Buffer.allocUnsafe(CHUNK_BYTES))
          : Buffer.allocUnsafe(this.chunkBytes);
      while (this.offset < size) {
        const length = Math.min(this.chunkBytes, size - this.offset);
        const bytesRead = readSync(fd, scratch, 0, length, this.offset);
        if (bytesRead === 0) break;
        this.offset += bytesRead;
        const lines: string[] = [];
        this.splitInto(scratch.subarray(0, bytesRead), lines);
        if (lines.length > 0) onBatch(lines);
      }
    } finally {
      closeSync(fd);
    }
  }

  private splitInto(chunk: Buffer, lines: string[]): void {
    let data = this.pending.length > 0 ? Buffer.concat([this.pending, chunk]) : chunk;
    let newline = data.indexOf(0x0a);
    while (newline !== -1) {
      const line = data.subarray(0, newline).toString("utf8");
      if (line.trim().length > 0) lines.push(line);
      data = data.subarray(newline + 1);
      newline = data.indexOf(0x0a);
    }
    this.pending = Buffer.from(data);
  }
}

/** Parses JSONL lines into plain objects, dropping anything that is not one. */
export function parseLines(lines: string[]): Record<string, unknown>[] {
  const records: Record<string, unknown>[] = [];
  for (const line of lines) {
    try {
      const parsed: unknown = JSON.parse(line);
      if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) {
        records.push(parsed as Record<string, unknown>);
      }
    } catch {
      // same leniency as parseTranscript: one bad line never aborts the read
    }
  }
  return records;
}
