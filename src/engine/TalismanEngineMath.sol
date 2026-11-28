// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";
import {LibString} from "solady/utils/LibString.sol";
import {Trigonometry} from "solidity-trigonometry/Trigonometry.sol";

/// @title TalismanEngineMath
/// @notice WAD vector arithmetic and number formatting for {TalismanEngineV1}.
/// @dev Every quantity is a signed WAD (1e18 is one) unless named otherwise.
library TalismanEngineMath {
    int256 internal constant WAD = 1e18;
    uint256 private constant PI = 3141592653589793238;

    function add(int256[3] memory a, int256[3] memory b) internal pure returns (int256[3] memory) {
        return [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
    }

    function sub(int256[3] memory a, int256[3] memory b) internal pure returns (int256[3] memory) {
        return [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
    }

    function scale(int256[3] memory a, int256 k) internal pure returns (int256[3] memory) {
        return [(a[0] * k) / WAD, (a[1] * k) / WAD, (a[2] * k) / WAD];
    }

    function neg(int256[3] memory a) internal pure returns (int256[3] memory) {
        return [-a[0], -a[1], -a[2]];
    }

    function dot(int256[3] memory a, int256[3] memory b) internal pure returns (int256) {
        return (a[0] * b[0] + a[1] * b[1] + a[2] * b[2]) / WAD;
    }

    function cross(int256[3] memory a, int256[3] memory b) internal pure returns (int256[3] memory) {
        return [(a[1] * b[2] - a[2] * b[1]) / WAD, (a[2] * b[0] - a[0] * b[2]) / WAD, (a[0] * b[1] - a[1] * b[0]) / WAD];
    }

    function length(int256[3] memory a) internal pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return int256(FixedPointMathLib.sqrt(uint256(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])));
    }

    /// @dev The zero vector stays zero.
    function normalize(int256[3] memory a) internal pure returns (int256[3] memory) {
        int256 len = length(a);
        if (len == 0) {
            return a;
        }
        return [(a[0] * WAD) / len, (a[1] * WAD) / len, (a[2] * WAD) / len];
    }

    /// @dev The unit normal of the triangle `a b c`, facing the side from
    ///      which it winds counter-clockwise; zero for a degenerate triangle.
    ///      The cross product is taken at full precision, where a WAD product
    ///      of short edges would round to zero, then scaled down before it is
    ///      squared so long edges cannot overflow.
    function faceNormal(int256[3] memory a, int256[3] memory b, int256[3] memory c)
        internal
        pure
        returns (int256[3] memory n)
    {
        int256[3] memory e1 = sub(b, a);
        int256[3] memory e2 = sub(c, a);
        n = [e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2], e1[0] * e2[1] - e1[1] * e2[0]];
        int256 m = _maxAbs(n);
        if (m > 1e24) {
            int256 k = m / 1e24;
            n = [n[0] / k, n[1] / k, n[2] / k];
        }
        return normalize(n);
    }

    function _maxAbs(int256[3] memory v) private pure returns (int256 m) {
        for (uint256 i; i < 3; ++i) {
            int256 x = v[i] < 0 ? -v[i] : v[i];
            if (x > m) {
                m = x;
            }
        }
    }

    function clamp01(int256 x) internal pure returns (int256) {
        if (x < 0) {
            return 0;
        }
        return x > WAD ? WAD : x;
    }

    /// @dev `x^n` by squaring, WAD base and integer exponent.
    function powInt(int256 x, uint256 n) internal pure returns (int256 r) {
        r = WAD;
        while (n > 0) {
            if (n & 1 == 1) {
                r = (r * x) / WAD;
            }
            x = (x * x) / WAD;
            n >>= 1;
        }
    }

    /// @dev `1 / tan(fov / 2)` for a field of view in WAD degrees, inside
    ///      (0, 180).
    function focalLength(int256 fovDegrees) internal pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 half = (uint256(fovDegrees) * PI) / (360 * 1e18);
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 s = Trigonometry.sin(half);
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 c = Trigonometry.cos(half);
        return (c * WAD) / s;
    }

    // --- formatting ----------------------------------------------------------

    /// @dev A signed tenths value as a decimal: 2851 is "285.1", -5 is "-0.5".
    function tenths(int256 v) internal pure returns (string memory) {
        bool negative = v < 0;
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 u = negative ? uint256(-v) : uint256(v);
        string memory body = u % 10 == 0
            ? LibString.toString(u / 10)
            : string.concat(LibString.toString(u / 10), ".", LibString.toString(u % 10));
        return negative ? string.concat("-", body) : body;
    }

    /// @dev A WAD as a decimal with at most `places` digits after the point,
    ///      truncated toward zero, trailing zeros dropped.
    function decimal(int256 wad, uint256 places) internal pure returns (string memory) {
        bool negative = wad < 0;
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 u = negative ? uint256(-wad) : uint256(wad);
        uint256 unit = 10 ** places;
        uint256 scaled = u / (1e18 / unit);
        uint256 whole = scaled / unit;
        uint256 frac = scaled % unit;
        string memory body = LibString.toString(whole);
        if (frac != 0) {
            uint256 digits = places;
            while (frac % 10 == 0) {
                frac /= 10;
                --digits;
            }
            string memory f = LibString.toString(frac);
            while (bytes(f).length < digits) {
                f = string.concat("0", f);
            }
            body = string.concat(body, ".", f);
        }
        return negative && (whole != 0 || frac != 0) ? string.concat("-", body) : body;
    }

    /// @dev `#rrggbb`.
    function hexColor(uint256 rgb) internal pure returns (string memory) {
        return string.concat("#", LibString.toHexStringNoPrefix(rgb & 0xFFFFFF, 3));
    }
}
