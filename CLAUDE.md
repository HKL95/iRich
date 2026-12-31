# Project rules

- Every release updates `README.md`. Check the Features list, Install and Updates sections, and screenshots against the release, and update `FEATURES.md` to match. Make the README change in the same change as the release.
- Every release attaches a source zip (`iRich-source.zip`, made by `git archive` of the release commit) to the GitHub release. Keep that step in `.github/workflows/build.yml` publish job.
