# Releases

A tag like `v0.2.0` starts the [release workflow](../.github/workflows/release.yml). It builds a universal app, signs and notarizes it, and publishes `PodLine-0.2.0.zip`. PodLine looks for exactly this name when it checks for updates, so don't rename the file.

The version in `Info.plist` must match the tag.

The repository needs the same settings as linkq:

| Kind | Name |
|---|---|
| Variable | `APPLE_TEAM_ID` |
| Secret | `MACOS_CERTIFICATE_P12_BASE64`, `MACOS_CERTIFICATE_PASSWORD` |
| Secret | `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` |

Note: updates work only while the repository is public, because the app reads the release list without signing in.
