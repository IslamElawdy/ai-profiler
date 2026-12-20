# CPU cores per session — design

## Intent

The user wants to see, per AI session, how its CPU load relates to the Mac's
cores, not only one percentage. Today a session shows `CPU 250%` (per core,
100% = one core).

## What macOS offers

- **No per-core figure per process.** The scheduler moves threads between
  cores all the time and exposes no "core 3: 40%" per process. Nothing can
  show that, Activity Monitor included.
- **Performance vs efficiency cores per process.** `proc_pid_rusage` with
  `RUSAGE_INFO_V6` returns `ri_user_ptime + ri_system_ptime`: the CPU time
  spent on performance cores. Checked on the user's M4 (4 P + 6 E cores): a
  one-core load of 96% split into 72% P and 24% E.
- **Core count.** The per-core figure divided by 100 is the number of cores
  the session keeps busy.

## Approaches

1. **Cores in the row, P/E split in the session window (picked).** Row stays
   short; the window has room for the split. Menu bar unchanged.
2. Split everywhere, including the row: the row is already full next to "Go
   to Chat" and would push memory out of sight.
3. Cores instead of percent: would break the match with Activity Monitor
   that the per-core scale exists for.

## Design (approved)

- **Popover row:** `CPU 250% · 2.5 cores · 512 MB`. The core count is
  independent of the Count CPU setting: on "Whole Mac" the row reads
  `CPU 25% · 2.5 cores · 512 MB`.
- **Session window:** `CPU 250% · P-cores 180% · E-cores 70% · 512 MB`. Each
  part follows the Count CPU setting, and the parts always add up to the
  shown total.
- **Menu bar:** unchanged.
- **Shared Codex process:** " · shared" stays at the end, as today.
- When the P-core time is unknown (first sample, a process that cannot be
  read), the window shows no split rather than a wrong one.

## Builder's calls

- Cores shown with one decimal (`0.0 cores` for an idle session), so the
  figure never jumps between formats.
- E-cores = shown total − shown P-cores, so the parts add up after rounding.
- The P-core time is measured over the same window as the CPU time, with the
  same rule for processes the last sample did not see.
- If `RUSAGE_INFO_V6` fails for a process, fall back to `RUSAGE_INFO_V2`
  with no P-core time.
