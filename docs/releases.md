# Releases

Just Maple is released the way Maple is: GitHub checks and tags a version, and Xcode Cloud
builds, signs and uploads it.

| When | What runs | What comes out |
| --- | --- | --- |
| A pull request | GitHub `apple` | Package tests, and unsigned iPhone and Mac builds |
| A merge to `main` | Xcode Cloud `Internal TestFlight Build` | iPhone and Mac builds in TestFlight |
| A tag `v1.2.3` | Xcode Cloud `Release` | iPhone and Mac builds that can be sent to the App Store |

## Release a version

1. In GitHub, run **Actions → release → Run workflow** on `main`. It runs the checks again,
   tags main's version (`MARKETING_VERSION`), and opens a pull request for the next one.
2. Merge that pull request. App Store Connect refuses more builds of a released version.
3. When Xcode Cloud's `Release` build is done, choose it for the version in App Store
   Connect, for iPhone and for Mac, and submit it for review. Nothing does this by itself.

If a run fails, run its failed jobs again: it keeps the same commit and never moves a tag.

## Xcode Cloud's Release workflow

It is set up in App Store Connect, not in this repository:

- Start condition: tag changes, tags beginning with `v`. It can also be started by hand, from
  such a tag, if a new tag doesn't start it. No push to a branch or pull request starts it.
- Clean build, with the same Xcode version as `Internal TestFlight Build`.
- Two archive actions for the `JustMaple` scheme, iOS and macOS, each with distribution
  preparation "App Store Connect".

All of the team's apps share one monthly allowance of Xcode Cloud hours. When it is used up,
builds are cancelled within seconds and the build's page says "Usage Limit Reached".

## Before the first release

- The privacy policy's address is `PRIVACY.md` on `main`. The app's About screen links to it.
- Private Cloud Compute is off (`NotebookChat.cloudAllowed`) until Apple gives the account
  its entitlement. Turning it on also changes `PRIVACY.md`.
