This is a Blood workspace (`workspace.blood`); the Bunkai package is in `app/`.
Run `blood guide` for syntax/laws, `blood guide std` for typed stdlib signatures, and `blood guide list` for all topics.
Run `blood check` and `blood test` after edits (both auto-sync disk).

## CPU and memory

Bunkai runs all day, so CPU and memory count as much as features. At rest it uses no CPU.

- **Animations**: whatever moves is a Core Animation layer in `app/tray.m`, at 60 fps, which macOS moves without work for the app. Follow `add_spinner` and `bunkai_spin`: a view that lets clicks through, over an empty `v.spacer` that `draw` leaves for it, hidden and without animations when nothing moves. Blood calls it only when it has to start or stop (`spinning` in `app/state.blood`).
- **Never animate with `ui`**: no `ui.kit.spinner`, canvas `drift`, `animate`, `transition`, `fade_enter`/`fade_exit`, `v.spring` or `cmds.animate`, and no timer that redraws. While something moves, those draw the whole window again on every refresh of the screen: a 14 pt spinner took 16% CPU and 100 MB, and takes 1.3% and nothing extra as a layer.
- Something that waits for the user, such as the update arrow, stands still. Only work that is going on moves.
- **Hidden means idle**: start nothing on a timer while `s.visible` is false. Set `s.due`, and `show` catches up. The menu bar menu scans for itself when it opens (`renew_menu`); the app loop stands still while that menu is open.
- A scan starts about 200 git processes, seconds of CPU. Do not add scans, and think twice before adding a git command per worktree to `scan`.
- Move large state (`Issues`, `Changes`) with `std.mem.swap` or `move` instead of `clone()`, and let go of it once it is closed.
- **Measure** a change that moves, repeats or runs in the background, before and after. CPU: how much `ps -o time= -p <pid>` grows in 10 seconds, of the app and of `WindowServer`. Memory: `footprint <pid>`, some seconds after the last redraw, because macOS takes graphics memory back late.
