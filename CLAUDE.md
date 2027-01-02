# Project rules

- Every release updates `README.md`. Check the Features list, Install and Updates sections, and screenshots against the release, and update `FEATURES.md` to match. Make the README change in the same change as the release.
- Every release attaches a source zip (`iRich-source.zip`, made by `git archive` of the release commit) to the GitHub release. Keep that step in `.github/workflows/build.yml` publish job.
- When the owner gives a new task, finish it and release it as a new version without asking whether to merge or release. Merge into `main` once the branch's build and tests pass; the workflow publishes the release.
