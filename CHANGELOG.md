# Changelog

## [1.8.0](https://github.com/nickkjolsing/menuremote/compare/v1.7.0...v1.8.0) (2026-12-17)


### Features

* add a Settings window with optional media key control ([#22](https://github.com/nickkjolsing/menuremote/issues/22)) ([96e45d4](https://github.com/nickkjolsing/menuremote/commit/96e45d4a989c108241693ac80afd80716ec2bbdc))

## [1.7.0](https://github.com/nickkjolsing/menuremote/compare/v1.6.0...v1.7.0) (2026-12-10)


### Features

* center the clickwheel and split the remote buttons ([cba3067](https://github.com/nickkjolsing/menuremote/commit/cba306734fc0018b21989209287c9a553b01d836))

## [1.6.0](https://github.com/nickkjolsing/menuremote/compare/v1.5.1...v1.6.0) (2026-12-08)


### Features

* support holding more remote buttons ([c462d61](https://github.com/nickkjolsing/menuremote/commit/c462d612ae34e30c554ecc1a452e3382a7107a05))

## [1.5.1](https://github.com/nickkjolsing/menuremote/compare/v1.5.0...v1.5.1) (2026-12-05)


### Bug Fixes

* recover when Apple TV discovery misses the saved device ([be5692d](https://github.com/nickkjolsing/menuremote/commit/be5692d50198de7df129192ae9221c4966bbd2d8))

## [1.5.0](https://github.com/nickkjolsing/menuremote/compare/v1.4.1...v1.5.0) (2026-12-04)


### Features

* improve remote and playback feedback ([f5d370c](https://github.com/nickkjolsing/menuremote/commit/f5d370c1fd59f0dfb6eb77815a1d4162dde1c87c))

## [1.4.1](https://github.com/nickkjolsing/menuremote/compare/v1.4.0...v1.4.1) (2026-12-02)


### Bug Fixes

* refresh artwork and refine remote volume controls ([f6665f8](https://github.com/nickkjolsing/menuremote/commit/f6665f8dc1c2d940b952a3b9e061ed9ad188f895))

## [1.4.0](https://github.com/nickkjolsing/menuremote/compare/v1.3.1...v1.4.0) (2026-11-25)


### Features

* add adaptive volume and setup app controls ([52f5c24](https://github.com/nickkjolsing/menuremote/commit/52f5c248cb13fe10925be5e7b4d0dc5f317072d7))

## [1.3.1](https://github.com/nickkjolsing/menuremote/compare/v1.3.0...v1.3.1) (2026-11-25)


### Bug Fixes

* restore new-device pairing with compatible SRP dependencies ([50e77dd](https://github.com/nickkjolsing/menuremote/commit/50e77dd4fdf6e9c1c7eb4bf6f9a74d6b69fc9520))
* retry the initial Apple TV search automatically ([2f9a60e](https://github.com/nickkjolsing/menuremote/commit/2f9a60ee3fd8be7875f001d02f0a408f34f2cd84))

## [1.3.0](https://github.com/nickkjolsing/menuremote/compare/v1.2.2...v1.3.0) (2026-11-25)


### Features

* bundle the Apple TV helper for self-contained installation ([bc8f458](https://github.com/nickkjolsing/menuremote/commit/bc8f458145583fbfe3de5fc6da1f1e74e87b55c7))

## [1.2.2](https://github.com/nickkjolsing/menuremote/compare/v1.2.1...v1.2.2) (2026-11-23)


### Bug Fixes

* keep the full remote icon visible in the menu bar ([aae8bb0](https://github.com/nickkjolsing/menuremote/commit/aae8bb09cd607b08f473067440688bcd5ee5d61d))

## [1.2.1](https://github.com/nickkjolsing/menuremote/compare/v1.2.0...v1.2.1) (2026-11-23)


### Bug Fixes

* restore center-button clicks while preserving holds ([67bfa21](https://github.com/nickkjolsing/menuremote/commit/67bfa2104d1d2ce90ce86458c487f2d4123a03b7))

## [1.2.0](https://github.com/nickkjolsing/menuremote/compare/v1.1.2...v1.2.0) (2026-11-21)


### Features

* add TV text entry, About window, and refined device picker ([97a8d57](https://github.com/nickkjolsing/menuremote/commit/97a8d57d2cc4dd75a227911c4e2724c59d6f882d))

## [1.1.2](https://github.com/nickkjolsing/menuremote/compare/v1.1.1...v1.1.2) (2026-11-21)


### Bug Fixes

* support holding the center button for context menus ([3f96825](https://github.com/nickkjolsing/menuremote/commit/3f968251ce76fe60ce7ba904bbb259f8a87796a6))

## [1.1.1](https://github.com/nickkjolsing/menuremote/compare/v1.1.0...v1.1.1) (2026-11-16)


### Bug Fixes

* restore playback controls and connection recovery ([d788e67](https://github.com/nickkjolsing/menuremote/commit/d788e679c8bd8cac2c30c7756a8a81713d9282b2))

## [1.1.0](https://github.com/nickkjolsing/menuremote/compare/v1.0.0...v1.1.0) (2026-11-13)


### Features

* add signed updates and improve Apple TV discovery ([cbcd1b3](https://github.com/nickkjolsing/menuremote/commit/cbcd1b3144d74a64264283205a85ed6ff64d91d3))

## 1.0.0 (2026-11-09)


### Features

* automate versioned macOS releases  Let users download a verified app instead of building from source. Review versions and changelogs through release PRs before publishing.  - workflows: add release-please, draft releases, pinned actions, and   Conventional Commit PR title checks - build: stamp the app version and source commit into the bundle - scripts: package an arm64 ZIP with a SHA-256 checksum; verify uploads   and preserve existing assets when retrying - tests: add 10 tests for package integrity and release publishing - README/docs: explain downloads, release setup, and signing limits - gitignore: exclude generated release packages  GitHub Actions must be allowed to create PRs. Developer ID signing and Apple notarization remain unconfigured. ([cce7567](https://github.com/nickkjolsing/menuremote/commit/cce75676386433fce51722d5640b2aa2e4d1d5b0))

## Changelog

Release notes are generated by release-please when a release PR is merged.
