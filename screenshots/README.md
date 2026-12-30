# Making the screenshots

The pictures in this folder show the real app with sample data. To take them again after a change to Bunkai:

```sh
screenshots/make.sh
```

It takes about half a minute. A second Bunkai opens and presses its own keys, so leave the keyboard and mouse alone until it says `Done`. Then look at the pictures before you commit them.

You need:

- what you need to build Bunkai, and `python3` from Apple's command line tools (`xcode-select --install`)
- an unlocked screen, preferably Retina: the pictures get the resolution of your screen
- permission for your terminal under System Settings > Privacy & Security > Screen & System Audio Recording

## Your own data stays out

The script copies the source, including changes you have not committed, to a temporary folder and builds it there. That copy gets its own home folder with sample projects, and a stand-in for `gh` that only knows the sample data. It captures only its own window. Your installed Bunkai keeps running, and the temporary folder is removed at the end.

## Changing what they show

| File | What is in it |
| --- | --- |
| `make.sh` | The keys to press and the pictures to take |
| `sample.py` | The projects, worktrees, issues, pull requests and people |
| `gh` | The stand-in for GitHub's `gh` |
| `demo_app.py` | The small changes to the copy, so that a script can press its keys |

For another picture, add its keys and a `shot name` line to `make.sh`, and raise the `4` in the check at the end. Only pull request 62 can be opened. Its files are in several folders, with one new, one deleted and two of the same name, so that the list of changes shows how it handles those. To open another one or an issue, add an answer for it at the end of `sample.py`.

Use made-up people, and check that nobody on GitHub has their names.

## When it stops working

- **"the source changed"**: `demo_app.py` looks for a few lines in `app/tray.m`, `app/view.blood` and `make-app.sh`. Update the line it names.
- **"Some screenshots are the same"**: the keys did not arrive. Run it again without touching anything. If it keeps happening, a key in `make.sh` may do something else now.
- **"Bunkai asked GitHub for something"**: add an answer for it at the end of `sample.py`, and its name in `gh`.
- **An empty issue or pull request list**: Bunkai stores or reads GitHub's answers differently now. Update the end of `sample.py` to match `app/issue/issues.blood`.
- **"needs commit 53ed855"**: the sample pull request is made from that commit, so it has to be in your clone. A shallow clone may not have it.
