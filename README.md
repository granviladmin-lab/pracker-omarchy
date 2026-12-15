# Pracker for Omarchy

Your Pracker board in the Omarchy bar. It shares one board with the web and Android apps.

- **Bar:** shows how many tasks are open and turns orange when an Immediate task needs you. Left click opens the board, right click opens the web app.
- **Board:** projects, the Start / Doing / Done columns, checklists, Immediate flags, editing and undo.
- **Search:** one box finds projects, tasks, notes, checklist steps, owners and file names across every project; choosing a result opens that task.
- **Keys:** `/` or `Ctrl+F` search (Up / Down and Enter pick a result), `N` new task, `U` undo, Up / Down change project, `Ctrl+S` save the open task, `Esc` back or close.

Gantt, wireframe, attachments, voice and AI stay in the web app ("Full app").

## Install or update

    omarchy plugin add https://github.com/granviladmin-lab/pracker-omarchy.git --enable

Or, from a clone, run `./install.sh`.

Then open Pracker, choose **Connect…**, and enter a private GitHub repository of your own to hold the board (an empty one is fine). It uses the GitHub sign-in from `gh`; no token is stored by the plugin.

## Remove

    omarchy plugin remove granviladmin.pracker

Local data stays in `~/.local/share/pracker/`.

## How it works

`pracker-engine` (Python, standard library only) stores the board, applies edits and syncs. The QML files only display `view.json` and send edits. Sync runs after each edit, every 20 seconds while the window is open and every 2 minutes otherwise. Merging follows the web app: newest edit per task wins, and deletions are remembered for 90 days. It refuses to sync with a public repository.

## Test

    PRACKER_WEB=../project-tracker/index.html python3 tests/test_engine.py

    tests/ui/run.py

The first tests the engine, the second clicks and types through the real interface offscreen. Both use a fake GitHub on localhost and never touch the real board.

## License

MIT. See [LICENSE](LICENSE).
