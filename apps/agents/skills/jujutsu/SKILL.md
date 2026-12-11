---
name: jujutsu
description: >-
  Use only when the user's requested task is to perform, explain, or
  troubleshoot Jujutsu (jj) version-control operations. Do not load for
  ordinary implementation tasks merely because the repository uses jj,
  or for routine status checks and commits required by repository
  instructions.
---

# Working with jj

Use `jj <command> --help` for flags and `jj help --keyword revsets` for
revision syntax. Use `jj` even when the repository also has a `.git` directory.

## Choose the change before acting

- `@` is a commit, not a staging area. Check `jj status` before editing:
  reuse an empty working copy; if it holds unrelated work, leave that change
  intact and start a new one on the intended parent.
- Preview the stack with `jj log --revision 'REVSET'` before rewriting it.
  Use change IDs across rewrites. Editing an ancestor also rebases its
  descendants; check them for conflicts.
- Before pushing a bookmark, check that it points to the last change you want
  reviewed, not the empty `@` above it. Push only the intended bookmark.

## Duplicate selected commits as a linear stack

A revset selects commits, not a sequence of patches. A path filter can skip
intermediate parents; duplicating the whole selection at once can produce
merge commits instead of a chain.

1. Identify the source change IDs in dependency order, oldest first.
2. Start with an empty `@` whose only parent is the intended destination.
3. Run this once per source change, stopping on the first conflict:

   ```sh
   jj duplicate --insert-before @ SOURCE_CHANGE_ID
   ```

   Each copy becomes the parent of `@`, so the next copy lands on top of it.
4. Inspect `jj log --revision 'DESTINATION::@'`. The first copy's only parent
   must be the destination; each later copy's only parent must be the previous
   copy. The empty `@` remains on top.
