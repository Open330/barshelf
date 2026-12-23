# Project Status

Project Status keeps the essential state of one local Git repository on the shelf:

- current branch or detached commit
- number of changes (Git status entries, not files; see below)
- upstream ahead/behind counts
- latest commit subject, hash, and relative time
- one-click Finder and repository-website actions

## Setup

Open the widget settings and choose **Project directory**. A path starting with `~` means your home folder; a relative path is not accepted, so Git never runs against an ambiguous working directory.

The widget is a workflow (BarShelf 0.7.48+) and needs no Deno. Git comes with Xcode or Apple's Command Line Tools; without them the card offers the `xcode-select --install` command and runs git again only when you press **Try Again**, because every run makes macOS offer the install.

An `origin` remote is optional. GitHub SSH remotes are converted to their HTTPS project page. Other HTTP(S) Git hosts get a generic **Remote** action.

## What the change count means

The number on the badge and the **Working tree** card counts entries in `git status`, not files. Each modified, staged, renamed or deleted path is one entry. A new folder that Git does not track yet is also one entry, however many files are inside it: three new files in `notes/` show as **1 change** (Korean: **변경 1개**), and the card notes that a new folder counts as one.

This is deliberate. The widget asks Git for `--untracked-files=normal`, Git's default, which stops at the first untracked folder instead of walking it. That keeps each refresh cheap in repositories with large untracked trees such as build output or `node_modules`, and it keeps the exact command that existing installs already allow. Run `git status --untracked-files=all` in Terminal when you need every file listed.

## Permissions

BarShelf's `git` source runs `/usr/bin/git` directly without a shell. Its allowlist permits only these exact argv shapes, with the selected directory occupying one wildcard argument:

```text
git -C <directory> status --porcelain=v2 --branch --untracked-files=normal
git -C <directory> log -1 --format=%h%x1f%s%x1f%ct
git -C <directory> remote get-url origin
```

Git output and the rendered view are marked sensitive because they can contain local paths, branch names, and commit subjects.
