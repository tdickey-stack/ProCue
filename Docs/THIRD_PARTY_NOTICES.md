# Third-party notices

ProCue uses libltc 1.3.2. Copyright notices include (C) 2006–2022 Robin Gareus, (C) 2005 Maarten de Boer, and (C) 2008–2009 Jan (individual files retain their applicable notices). The library is licensed under the GNU Lesser General Public License, version 3 or, at your option, any later version. It is supplied without warranty; see the complete license texts included with the source and app.

Source: https://github.com/x42/libltc

Pinned tag: `v1.3.2`

Pinned commit: `bf84b01097a1789c0296cc5fcfc3bf4608407930`

The upstream implementation is unmodified. ProCue adds a local SwiftPM package manifest and copies the public `src/ltc.h` header into `include/ltc.h` to expose a C module. The library is dynamically linked and included as `ProCue.app/Contents/Frameworks/libLTC.dylib`.

The complete corresponding libltc source is in `Vendor/libltc` and is also packaged as `Contents/Resources/libltc-source.tar.gz` in the app. The LGPL text is in `Vendor/libltc/COPYING`; the incorporated GPLv3 text is in `Vendor/libltc/COPYING.GPL3`.

To rebuild the library, run `swift build -c release --package-path Vendor/libltc` with Apple's Swift toolchain, then replace the app's `Contents/Frameworks/libLTC.dylib` with the resulting library. Re-sign the replacement and the app locally with `codesign --force --sign -` (library first, then app). You may modify/replace the library and reverse engineer the application for debugging such modifications as permitted by the LGPL. Do not remove the third-party notices or corresponding source when sharing this MVP.

The ProPresenter API schema is provided by Renewed Vision at https://openapi.propresenter.com/swagger.json and is retained for integration reference. ProCue is an independent tool and is not affiliated with or endorsed by Renewed Vision, MultiTracks, Vista, or Audinate.


## Sparkle

ProCue includes Sparkle 2.10.1, the open-source macOS update framework, under its bundled permissive license. Complete notices are in `Vendor/Sparkle/LICENSE` and the app’s `Contents/Resources/Licenses/Sparkle.txt`. Sparkle includes third-party components whose notices are retained there.

Official release: https://github.com/sparkle-project/Sparkle/releases/tag/2.10.1

The unmodified official SwiftPM binary distribution is vendored to keep builds reproducible. SHA-256 of the downloaded archive: `4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a`.
