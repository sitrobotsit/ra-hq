# Ra HQ data

A local build keeps everything in `data/state.json` (git-ignored; the previous save is `state.backup.json`). The app watches the file and reloads when something else changes it, so editing it live is safe. Write valid JSON, and replace the file atomically (write a temp file, then `mv`).

Top level is one object:

- `tasks`: array of `{ id, t, p, wk, d, done, o, dd }`
  - `id` unique string, `t` title, `p` project name (free text, e.g. "ASB", "On Loan", "Tidelines", "JetVesper")
  - `wk`: Monday of the week as `YYYY-MM-DD`, or `null` for the backlog
  - `d`: day as `YYYY-MM-DD` inside that week, or `null`
  - `done`: boolean, `dd`: date finished (`YYYY-MM-DD`, set when done)
  - `o`: `"c"` if Claude can take it (shown in the "For Claude" list), else `""`
- `p_<Habit>_<YYYY-MM-DD>`: practice ticks, Habit is `Voice`, `Guitar` or `Spanish`, value `true`
- `rev_<Monday>`: weekly review note (string)
- `msL`, `msD`: countdown label and date
- Older keys (`leave`, `name1-4`, `ready1-4`, `g1-g6`) are unused.
