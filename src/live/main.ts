import { serveUsage, usageReport } from "./usage.js";
import { runLive } from "./run.js";

/** Replaced by esbuild (`--define:PROFILER_VERSION=...`) in scripts/bundle.sh. */
declare const PROFILER_VERSION: string | undefined;
const version = typeof PROFILER_VERSION === "string" ? PROFILER_VERSION : "0.0.0";

/**
 * Standalone entry for the collector alone — what the macOS app bundles as a
 * single executable. It skips cli/index.ts so the bundle carries none of the
 * TUI's dependencies, and avoids top-level await so it can be bundled as CJS,
 * the only format a Node single executable runs on every supported version.
 */
if (process.argv.includes("--usage-stream")) void serveUsage((line) => process.stdout.write(line));
else if (process.argv.includes("--usage"))
  void usageReport().then((report) => console.log(JSON.stringify(report)));
else
  void runLive({ once: process.argv.includes("--once"), version }).then((exitCode) => process.exit(exitCode));
