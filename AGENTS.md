# Albedo iOS agent instructions

- Follow the shared Albedo guidance from the workspace root
  (`.agents/guidance/albedo/dispatcher.md`). This file is authoritative for
  iOS-specific rules.
- Pull requests target `dev`. Branches: `feat/ISSUE_NUMBER-short-description`
  (or `fix/`, `docs/`, `chore/`).
- Sign in only through OAuth 2.0 Authorization Code + PKCE with the public
  mobile client. Never embed a client secret or use the password grant.
- Store tokens only in the Keychain. Never log tokens.
- Allow non-HTTPS loads only in the Debug configuration.
- Keep base URLs and the OAuth client ID in `.xcconfig` files, not code.
- Generate the Xcode project from `project.yml`; do not commit hand edits to
  generated project files.
- Keep user-facing strings in the String Catalog with English and Sinhala.
- Do not add dependencies without a clear need stated in the issue or PR.
- Keep `AlbedoKit` free of Apple-only frameworks (no SwiftUI, UIKit,
  CryptoKit, Security or AuthenticationServices) so its tests run on Linux;
  platform code lives in the app target behind small protocols.
- Validation: `swift test --package-path AlbedoKit` and
  `scripts/xtool.sh dev build --ipa` run on Linux and macOS. `swiftlint` and
  the simulator `xcodebuild` build and test need macOS; on Linux, rely on the
  macOS GitHub Actions workflow for those and say so in the handoff.
- When adding Info.plist build settings, add them to `Config/*.xcconfig`;
  `scripts/xtool.sh` substitutes every `$(NAME)` in
  `Albedo/Support/Info-Debug.plist` from `Config/Debug.xcconfig`. Change both
  Info.plists together; `scripts/check-info-plists.sh` fails if they differ
  in anything but the Debug ATS exception.
- Request only `scope=read write` at sign-in; never `openid` (the refresh
  grant fails for such sessions). Use an ephemeral web authentication session.
- Debug-only code paths (fixtures for screenshots) stay inside `#if DEBUG`.
- Include simulator screenshots for UI changes in pull requests.
