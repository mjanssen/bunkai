# Bunkai

Bunkai is a macOS menu bar app that shows all your git worktrees in one place, together with the GitHub issues and pull requests of each project. Press `⌃⌥B` (Control + Option + B) anywhere to open it, and again to hide it.

![The worktrees of all projects, with one selected that would conflict in a rebase](screenshots/worktrees.png)

## What it does

**Worktrees.** See which branches are behind main, which would conflict in a rebase and which look abandoned. Open one in your terminal, or add, rebase, push and remove them. Bunkai asks before it rebases, force-pushes or removes anything, and a rebase that hits conflicts is rolled back.

**Issues.** Search, read, comment, edit, label, assign and close. You can also start a worktree straight from an issue.

![The open issues of a project](screenshots/issues.png)

**Pull requests.** Read the changes with vim keys, jump to where a name is defined or used, and comment on lines. Your comments stay on your Mac until you submit the review. You can also check out a pull request as a worktree.

![The open pull requests of a project, with their reviews and checks](screenshots/pull-requests.png)

![The changes of a pull request, with a discussion under a line of code](screenshots/changes.png)

The screenshots show sample data.

## Install

You need:

- macOS 15 or later
- git
- [Blood](https://github.com/anomalyco/blood) 0.0.25, to build the app
- [GitHub's `gh`](https://cli.github.com), for issues and pull requests: `brew install gh`, then `gh auth login`

Then run this in a clone of this repository:

```sh
./make-app.sh install
```

This builds Bunkai, puts it in `/Applications` and starts it. The first time, it asks which terminal you use and where your projects are. It looks in `~/code` unless you choose other folders. You can change both later with `⌘,`, where you also see which version is installed.

When `main` on GitHub has something newer, an arrow appears at the bottom right. Click it, or press `⌘U`, to install the update. This needs the clone you installed from, so keep it.

Bunkai builds with exactly Blood 0.0.25. If you have a newer version, it may refuse to build Bunkai. Tell it to use 0.0.25 instead:

```sh
BLOOD_TOOLCHAIN=0.0.25 ./make-app.sh install
```

## Keys

Bunkai works with the mouse, but it is made for the keyboard. Actions show their key on the right, and the bottom of the window shows the keys to move around. These are the ones to start with:

| Key | What it does |
| --- | --- |
| `⌃⌥B` | Open or hide Bunkai, from any app (Control + Option + B) |
| `j` / `k` | Move down / up |
| `/` | Search |
| `⏎` | Open the worktree, or read the issue or pull request |
| `gt` | Next tab: worktrees, issues, pull requests |
| `a` | Add a worktree, or assign people to an issue or pull request |
| `r` | Rebase onto main, or review a pull request |
| `p` | Create a pull request |
| `dd` | Remove a worktree (its branch is kept) |
| `J` / `K` | Next / previous comment, while reading an issue or pull request |
| `e` | Edit the description or the comment you are at |
| `d` | View a pull request's changes |
| `⌘U` | Install the update, when there is one |
| `q` | Hide Bunkai |

## Working on it

The code is in `app/`. After a change, run:

```sh
blood check
blood test
```

If the change is visible in the screenshots, [take them again](screenshots/README.md).
