---
description: Backport nixpkgs packages onto a fresh upstream-based change
argument-hint: "<branch> <package> [package ...]"
---

Backport the requested nixpkgs packages as a linear stack. Interpret the first argument below as the upstream target branch name and the remaining arguments as package names. If either is missing, show `/nixpkgs-backport <branch> <package> [package ...]` and stop without changing the repository.

Arguments: $ARGUMENTS

1. Identify the target upstream branch and package names. Locate the package directories (usually `pkgs/by-name/<prefix>/<name>`). Use `master@upstream` as the source unless the request names another revision. Run `jj status` and stop if the working copy has uncommitted changes.
2. Fetch both the source and target branches from `upstream` before selecting commits. For example:

   ```sh
   jj git fetch --remote upstream --branch master --branch release-26.11
   ```

   Stop if the fetch fails or either remote bookmark is missing; don't use stale refs or fall back to a local bookmark.
3. Create a fresh change directly above the fetched target, for example `jj new release-26.11@upstream`. Confirm `@` is empty and has the fetched target as its sole parent. Don't reuse or extend an existing backport stack.
   If jj new <branch>@upstream reports skipped checkout updates and @ is not empty, run jj status and inspect the diff against the fetched target. If the pre-switch working
   copy was clean, @ is still the fresh change created by this command, and all differences are explained by the skipped updates, run jj abandon @ once. Confirm that the
   replacement @ is empty, conflict-free, and has the fetched target as its sole parent. If any check fails, stop. Never abandon a pre-existing change or a conflict introduced
   by jj duplicate.
4. List candidate commits by package path. For example, with the working copy on the target base:

   ```sh
   jj log --no-graph --revisions '(@-..master@upstream) & files("pkgs/by-name/pa/paseo" | "pkgs/by-name/pa/paseo-relay" | "pkgs/by-name/pa/paseo-hub")' --summary
   ```

   The ancestry range excludes identical commits, not equivalent patches with different IDs. Check the target package history and candidate diffs for changes already backported or superseded. Inspect mixed-scope commits and dependencies outside the selected paths before copying; don't silently pull in unrelated changes. Report packages with no missing commits.
5. Copy the selected commits oldest first, in dependency order. For each full source commit ID, run `jj duplicate --insert-before @ SOURCE_COMMIT` as a separate invocation. The empty working copy stays above the newest copy. Don't pass the filtered revset directly to `jj duplicate`: that can produce merge commits. Stop on conflicts instead of stacking more updates on top of them.
6. Verify every new commit has one parent and no conflicts, and the range changes only the intended files. For the example release base:

   ```sh
   jj log --revisions 'release-26.11@upstream..@' --template 'commit_id.short(8) ++ " parents=" ++ parents.len() ++ if(conflict, " CONFLICT") ++ " " ++ description.first_line() ++ "\n"'
   jj diff --from release-26.11@upstream --to @- --summary
   nix-instantiate --eval --strict -A paseo.version
   ```

   Evaluate each requested package's version at both the fetched target and the final stack tip. Compare package files with the selected source when carrying all its changes; account for any intentional release-specific differences. Version evaluation isn't a build check.
7. Report the new tip, resulting versions, and verification performed. Report packages with no missing commits separately. Leave the working copy on the stack. Don't move local bookmarks or push unless asked.

   If any packages were backported, end the report with exactly one plain-text title line. Write `[Backport <branch>]` once, followed by a space and one `<package>: <old> -> <new>` entry per backported package in argument order. Use the evaluated versions and separate entries with a comma and a space. For example:

   `[Backport release-26.11] paseo: 1.0.0 -> 1.2.0, paseo-relay: 0.8.0 -> 0.9.1`
