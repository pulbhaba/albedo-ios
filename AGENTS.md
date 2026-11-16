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
- Validation needs macOS (once scaffolded): `swift test --package-path
  AlbedoKit`, `xcodebuild` build and test, `swiftlint`. On Linux, rely on CI
  and say so in the handoff.
- Include simulator screenshots for UI changes in pull requests.
