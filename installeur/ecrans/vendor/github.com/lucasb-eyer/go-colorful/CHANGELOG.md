# Changelog
All notable changes to this project will be documented in this file.

This project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

The format of this file is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
but only releases after v1.0.3 properly adhere to it.

## [Unreleased]

## [1.4.1] - 2026-08-02
### Fixed
- Corrected `D50ToD65` to use the CSS Color 4 matrix inverse of `D65ToD50`.

## [1.4.0] - 2026-03-28
### Added
- Constructors, decomposers, and blend functions for the CSS Color Level 4 wide-gamut RGB color spaces `DisplayP3`, `A98Rgb`, `ProPhotoRgb`, and `Rec2020`
- `XyzD50`, `Color.XyzD50`, `D50ToD65`, and `D65ToD50` for working with D50-based color spaces
- `HexColor` now implements `fmt.Stringer`

## [1.3.0] - 2025-09-08
### Added
- `BlendLinearRgb`
- `DistanceRiemersma`
- Introduce a function for sorting colors
- YAML marshal/unmarshal support
- Add support for OkLab and OkLch
- Functions that use randomness now support specifying a custom source
- Functions BlendOkLab and BlendOkLch

## Changed
- `Hex()` parsing is much faster. However, it doesn't tolerate hex codes with alpha anymore (previously ignoring the alpha was unintentional).

### Fixed
- Fix bug when doing HSV/HCL blending between a gray color and non-gray color
- Docs for HSV/HSL were updated to note that hue 360 is not allowed

### Deprecated
- `DistanceLinearRGB` is deprecated for the name `DistanceLinearRgb` which is more in-line with the rest of the library


## [1.2.0] - 2021-01-27
This is the same as the v1.1.0 tag.

### Added
- HSLuv and HPLuv color spaces
- CIE LCh(uv) color space, called `LuvLCh` in code
- JSON and envconfig serialization support for `HexColor`
- `DistanceLinearRGB`

### Fixed
- RGB to/from XYZ conversion is more accurate
- A bug in `XYZToLuvWhiteRef` that only applied to very small values was fixed
- `BlendHCL` output is clamped so that it's not invalid
- Properly documented `DistanceCIE76`
- Some small godoc fixes


## [1.0.3] - 2019-11-11
- Remove SQLMock dependency


## [1.0.2] - 2019-04-07
- Fixes SQLMock dependency


## [1.0.1] - 2019-03-24
- Adds support for Go Modules


## [1.0.0] - 2018-05-26
- API Breaking change in `MakeColor`: instead of `panic`ing when alpha is zero, it now returns a secondary, boolean return value indicating success. See [the color.Color interface](#the-colorcolor-interface) section and [this FAQ entry](#q-why-would-makecolor-ever-fail) for details.


## [0.9.0] - 2018-05-26
- Initial version number after having ignored versioning for a long time :)
