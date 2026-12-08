# Project Status

Project Status keeps the essential state of one local Git repository on the shelf:

- current branch or detached commit
- changed-file count
- upstream ahead/behind counts
- latest commit subject, hash, and relative time
- one-click Finder and repository-website actions

## Setup

Open the widget settings and choose **Project directory**. A path starting with `~` means your home folder; a relative path is not accepted, so Git never runs against an ambiguous working directory.

The widget is a workflow (BarShelf 0.7.48+) and needs no Deno. Git comes with Xcode or Apple's Command Line Tools; without them the card offers the `xcode-select --install` command and runs git again only when you press **Try Again** or open the card, because every run makes macOS offer the install.

An `origin` remote is optional. GitHub SSH remotes are converted to their HTTPS project page. Other HTTP(S) Git hosts get a generic **Remote** action.

## Permissions

BarShelf's `git` source runs `/usr/bin/git` directly without a shell. Its allowlist permits only these exact argv shapes, with the selected directory occupying one wildcard argument:

```text
git -C <directory> status --porcelain=v2 --branch --untracked-files=normal
git -C <directory> log -1 --format=%h%x1f%s%x1f%ct
git -C <directory> remote get-url origin
```

Git output and the rendered view are marked sensitive because they can contain local paths, branch names, and commit subjects.
