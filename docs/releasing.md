# Releasing

A version is published by pushing its tag. GitHub Actions does the rest, and no password or token is stored anywhere.

## Release a version

1. See that the last [CI run](https://github.com/DaPotatoMan/mixpanel_plus/actions/workflows/ci.yml) on `main` passed.
2. Read the top section of `CHANGELOG.md` as an app developer would. It becomes the release notes.
3. Tag the commit and push the tag:

```sh
git switch main
git pull
git tag v0.2.0
git push origin v0.2.0
```

The [Publish workflow](../.github/workflows/publish.yml) then does this, in order:

| Step | Stops the release when |
|---|---|
| Check the release | The tag isn't the `version` in `pubspec.yaml`, `CHANGELOG.md` has no section for it, the commit isn't on `main`, or a test fails |
| Publish to pub.dev | pub.dev's own checks find an error or a warning |
| Create the GitHub release | Never. It runs last, with the changelog section as its notes. |

**A published version can't be changed or deleted.** pub.dev only lets you retract it for seven days, which hides it from new installs. Fix a mistake with a new version.

If a step before the upload fails, nothing was published. Remove the tag, fix the problem on `main`, and tag again:

```sh
git push origin :v0.2.0
git tag -d v0.2.0
```

## Between releases

The `version` in `pubspec.yaml` is the next version to publish, and the top section of `CHANGELOG.md` describes it. It is published when its tag exists: `git tag --list v0.2.0`.

The first change after a release that an app developer can notice starts the next version. In that change:

1. Choose the number. Below 1.0.0, a change that breaks apps raises the middle number and anything else raises the last one.
2. Set it in `pubspec.yaml` and in `DesktopDevice.libraryVersion`, which is sent with every event. A test fails when the two differ.
3. Add `## <version>` to the top of `CHANGELOG.md`, with a line for the change.

Later changes add their lines to that section.

For a pre-release, use a version like `0.2.0-beta.1` and the tag `v0.2.0-beta.1`. pub.dev and GitHub both mark it as a pre-release.

## What runs when

| Workflow | Runs on | Does |
|---|---|---|
| [CI](../.github/workflows/ci.yml) | Every push to `main` and every pull request | Checks formatting and `dart analyze`, asks pub what it would refuse, and runs the tests on Linux and Windows with the newest Flutter, and on Linux with the oldest Flutter the pubspec allows |
| [Publish](../.github/workflows/publish.yml) | A pushed tag like `v0.2.0` | The steps above |

The upload uses the Dart team's [publishing workflow](https://dart.dev/tools/pub/automated-publishing). pub.dev accepts it because GitHub vouches that it comes from a tag in this repository.

## Setting it up, once

pub.dev can only accept uploads from GitHub for a package that already exists, so the first version is published by hand.

1. Publish the first version from your computer: `flutter pub publish`.
2. On pub.dev, open the package's **Admin** tab. Under **Automated publishing**, enable publishing from GitHub Actions, with the repository `DaPotatoMan/mixpanel_plus` and the tag pattern `v{{version}}`.
3. Tag that first version and push the tag, as above. Its Publish run fails at the upload, because the version is already there. That one failure is expected. Create its GitHub release by hand: `gh release create v0.1.0 --notes "First release."`.

From the second version on, pushing the tag is all there is to do.
