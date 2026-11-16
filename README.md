# Albedo iOS

Native iOS client for Albedo. It provides the same features as the web
frontend (`albedo-fe`): browsing and reading novels, the personal library,
manuscript editing, editor role requests, and admin promotion approvals.

> Status: planning. The app has not been scaffolded yet. See the open issues
> for the implementation roadmap.

## Planned stack

- Swift 6, SwiftUI, iOS 17+
- XcodeGen `project.yml`; app logic in the local `AlbedoKit` Swift package
- `URLSession` async/await, `Codable`
- `ASWebAuthenticationSession` for OAuth 2.0 Authorization Code + PKCE;
  tokens in the Keychain

Building requires macOS with Xcode. CI runs on GitHub Actions macOS runners.

## Backend services

| Service | Repository | Local URL from the simulator |
| --- | --- | --- |
| Auth | `albedo-auth` | `http://localhost:8080` |
| Novels | `albedo-novels` | `http://localhost:8000` |

Run the local stack from `albedo-infrastructure`.

## Workspace

This repository is checked out at `mobile/ios` by the `albedo-manifest`
workspace manifest.
