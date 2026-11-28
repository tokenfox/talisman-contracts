// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DynamicBufferLib} from "solady/utils/DynamicBufferLib.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";
import {LibSort} from "solady/utils/LibSort.sol";
import {LibString} from "solady/utils/LibString.sol";
import {TalismanEngineMath as M} from "./TalismanEngineMath.sol";
import {Background, BackgroundKind, EngineFrame, EngineStyle} from "./TalismanEngineTypes.sol";

/// @title TalismanEngineSvgV1
/// @notice Writes the SVG image for {TalismanEngineV1}.
/// @dev Pure. Takes a frame the engine has already validated, culled,
///      projected, lit and sorted, and draws it: Gouraud blends as one
///      gradient per corner added together, with a two-layer approximation
///      for renderers that cannot add colours, and overlaps resolved by
///      painter's order, farthest face first, cutting crossing faces into
///      pieces ordered by their own depth.
contract TalismanEngineSvgV1 {
    using DynamicBufferLib for DynamicBufferLib.DynamicBuffer;

    int256 private constant WAD = 1e18;

    /// @dev Screen coordinates are kept in tenths of a pixel.
    int256 private constant TENTHS = 10;
    /// @dev Lifts depths clear of zero so they sort as unsigned keys.
    int256 private constant DEPTH_OFFSET = 1e40;
    /// @dev The cell number that stands for a whole face; pieces count from
    ///      one, so at equal depth the whole face sorts before its pieces.
    uint256 private constant WHOLE = 0;
    /// @dev How far a piece's clip reaches past its own edges, in tenths.
    int256 private constant CLIP_GROWTH = 5;
    /// @dev The furthest a grown outline's corner moves, in growths.
    int256 private constant MAX_CORNER_SHIFT = 3;
    /// @dev How far an exact blend's layers reach past its clip, in tenths:
    ///      beyond any anti-aliasing, so only the clip's edge is smoothed.
    int256 private constant LAYER_GROWTH = 30;
    /// @dev How far two faces must overlap on screen, in tenths, to be cut.
    int256 private constant OVERLAP_MARGIN = 10;
    /// @dev A face whose third corner strays from the blend of the other two
    ///      by fewer channel levels than this is drawn without the overlay.
    int256 private constant OVERLAY_THRESHOLD = 2;

    /// @dev Where the renderer can add colours, each blended face shows its
    ///      exact layers and hides its approximate ones; elsewhere the reverse.
    string private constant EXACT_STYLE =
        "<style>.e{display:none}@supports (mix-blend-mode:plus-lighter){.e{display:inline}.a{display:none}}</style>";

    string private constant INVERT_FILTER =
        '<filter id="inv" color-interpolation-filters="sRGB"><feColorMatrix values="-1 0 0 0 1 0 -1 0 0 1 0 0 -1 0 1 0 0 0 1 0"/></filter>';

    /// @dev A linear ramp across a face: from corner `lo` it rises along the
    ///      unit direction (ux, uy) to corner `hi`, `span` further on, in
    ///      WAD-scaled tenths.
    struct Ramp {
        bool ok;
        uint256 lo;
        uint256 hi;
        int256 ux;
        int256 uy;
        int256 span;
    }

    /// @dev Output buffers, the running gradient id, and how far a face
    ///      gradient's vector reaches, in tenths.
    struct Svg {
        DynamicBufferLib.DynamicBuffer defs;
        DynamicBufferLib.DynamicBuffer fills;
        uint256 gradients;
        uint256 clips;
        int256 reach;
        bool exact;
    }

    /**
     * @notice Draws a frame as an SVG image.
     * @param frame The faces to draw, projected and lit, farthest first.
     * @param style How the image is drawn.
     * @param meshFaces The mesh's faces, by vertex index, to tell which faces share a corner.
     * @return The `<svg ...>` document.
     * @dev Expects a frame and style that {TalismanEngineV1} has validated and built; call the engine instead.
     */
    function renderSvg(EngineFrame memory frame, EngineStyle memory style, uint256[3][] memory meshFaces)
        external
        pure
        returns (string memory)
    {
        Svg memory svg;
        svg.reach = int256(uint256(style.size)) * TENTHS * 2;
        int256 piece = int256(uint256(style.pieceSize)) * TENTHS;
        uint256 cap = piece == 0 ? 1 : style.maxPieces;
        if (style.wireframe) {
            _emitWireframe(svg, frame, style.gouraud, piece, cap);
        } else {
            _emitFaces(svg, frame, style, piece, cap, meshFaces);
        }
        return _document(svg, style);
    }

    // --- svg -----------------------------------------------------------------

    function _document(Svg memory svg, EngineStyle memory style) private pure returns (string memory) {
        string memory size = LibString.toString(style.size);
        DynamicBufferLib.DynamicBuffer memory out;
        out.p(
            bytes(
                string.concat(
                    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ',
                    size,
                    " ",
                    size,
                    '" width="',
                    size,
                    '" height="',
                    size,
                    '">\n'
                )
            )
        );
        Background memory bg = style.background;
        bool gradientBg = bg.kind == BackgroundKind.VerticalGradient;
        if (gradientBg || style.invert || svg.defs.data.length != 0 || svg.exact) {
            out.p("<defs>");
            if (gradientBg) {
                out.p(
                    bytes(
                        string.concat(
                            '<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="',
                            M.hexColor(bg.top),
                            '"/><stop offset="1" stop-color="',
                            M.hexColor(bg.bottom),
                            '"/></linearGradient>'
                        )
                    )
                );
            }
            if (style.invert) {
                out.p(bytes(INVERT_FILTER));
            }
            if (svg.exact) {
                out.p(bytes(EXACT_STYLE));
            }
            out.p(svg.defs.data);
            out.p("</defs>\n");
        }
        if (style.invert) {
            out.p('<g filter="url(#inv)">\n');
        }
        if (bg.kind != BackgroundKind.Transparent) {
            out.p(
                bytes(
                    string.concat(
                        '<rect width="',
                        size,
                        '" height="',
                        size,
                        '" fill="',
                        gradientBg ? "url(#bg)" : M.hexColor(bg.top),
                        '"/>\n'
                    )
                )
            );
        }
        string memory width = M.tenths(int256(uint256(style.strokeWidth)));
        if (style.wireframe) {
            out.p(bytes(string.concat('<g fill="none" stroke-linecap="round" stroke-width="', width, '">\n')));
            out.p(svg.fills.data);
            out.p("</g>\n");
        } else if (style.seams) {
            out.p(bytes(string.concat('<g stroke-linejoin="round" stroke-width="', width, '">\n')));
            out.p(svg.fills.data);
            out.p("</g>\n");
        } else {
            out.p(svg.fills.data);
        }
        if (style.invert) {
            out.p("</g>\n");
        }
        out.p("</svg>");
        return out.s();
    }

    /// @dev Faces cut into pieces, ordered by depth among all the pieces of
    ///      all the faces: a long face can pass in front of another at one end
    ///      and behind it at the other. Every piece is painted with its face's
    ///      layers, whose gradients span the whole face, so cutting changes
    ///      the order but no colour.
    ///
    ///      A cut face is defined once, its layers together, and drawn whole at
    ///      the depth of its farthest corner; its pieces are that drawing
    ///      clipped to each piece. A piece's only anti-aliased edge is its
    ///      clip, with the same finished colours on both sides, so the cuts
    ///      never show. Everything that should cover the face is nearer than
    ///      that corner, so is still drawn after it.
    function _emitFaces(
        Svg memory svg,
        EngineFrame memory frame,
        EngineStyle memory style,
        int256 piece,
        uint256 cap,
        uint256[3][] memory meshFaces
    ) private pure {
        uint256 faces = frame.order.length;
        string[] memory bases = new string[](faces);
        string[] memory overlays = new string[](faces);
        string[3][] memory corners = new string[3][](faces);
        uint256[] memory keys = new uint256[](faces * (cap * cap + 1));
        uint256 count;
        bool[] memory cut = piece == 0 ? new bool[](faces) : _conflicts(frame, meshFaces);
        for (uint256 i; i < faces; ++i) {
            (bases[i], overlays[i], corners[i]) = _facePaints(svg, frame, frame.order[i], style.gouraud);
            count = _facePieceKeys(keys, count, frame, i, cut[i] ? piece : int256(0), cap);
        }
        _sort(keys, count);
        for (uint256 q; q < count; ++q) {
            uint256 i = keys[q] >> 16 & 0xFFFFFFFFFFFF;
            uint256 cell = keys[q] >> 4 & 0xFF;
            string memory shape;
            if (keys[q] & 0xF == 1 || cell == WHOLE) {
                shape = _faceShape(svg, frame, frame.order[i], [bases[i], overlays[i]], corners[i], style.seams);
            }
            _emitDrawing(svg, frame, keys[q], q, shape);
        }
    }

    /// @dev One drawing from the sort: a whole face inline, a cut face defined
    ///      and drawn whole, or one piece of it drawn clipped.
    function _emitDrawing(Svg memory svg, EngineFrame memory frame, uint256 key, uint256 q, string memory shape)
        private
        pure
    {
        uint256 i = key >> 16 & 0xFFFFFFFFFFFF;
        uint256 cell = key >> 4 & 0xFF;
        uint256 n = key & 0xF;
        string memory id = string.concat("f", LibString.toString(i));
        if (n == 1) {
            svg.fills.p(bytes(shape));
        } else if (cell == WHOLE) {
            svg.defs.p(bytes(string.concat('<g id="', id, '">', shape, "</g>")));
            svg.fills.p(bytes(string.concat('<use href="#', id, '"/>\n')));
        } else {
            string memory clip = string.concat("c", LibString.toString(q));
            svg.defs
                .p(
                    bytes(
                        string.concat(
                            '<clipPath id="',
                            clip,
                            '"><polygon points="',
                            _piecePoints(frame, frame.order[i], cell - 1, n),
                            '"/></clipPath>'
                        )
                    )
                );
            svg.fills.p(bytes(string.concat('<use href="#', id, '" clip-path="url(#', clip, ')"/>\n')));
        }
    }

    /// @dev A face's base layer and any overlay. The seam is stroked on the
    ///      face itself, so it sits at the face's own depth: a pass of its own
    ///      beneath every fill would be covered by farther faces and let them
    ///      show through the gaps. With an overlay the order is base fill,
    ///      overlay fill, base stroke, overlay stroke: the opaque base stroke
    ///      resets the band either side of the edge, and the overlay is then
    ///      laid over it exactly once, inside the face and out.
    ///
    ///      A face with `corners` also carries its exact blend, shown in place
    ///      of the layers wherever the renderer can add colours (see
    ///      {_cornerPaints}), grouped under a clip of the face grown half a
    ///      pixel so neighbouring faces meet without a hairline.
    function _faceShape(
        Svg memory svg,
        EngineFrame memory frame,
        uint256 f,
        string[2] memory paints,
        string[3] memory corners,
        bool seams
    ) private pure returns (string memory shape) {
        string memory open = string.concat('<polygon points="', _points(frame.sx[f], frame.sy[f]), '" ');
        (string memory base, string memory overlay) = (paints[0], paints[1]);
        if (bytes(overlay).length == 0) {
            return string.concat(open, 'fill="', base, seams ? string.concat('" stroke="', base) : "", '"/>\n');
        }
        shape = string.concat(open, 'fill="', base, '"/>\n', open, 'fill="', overlay, '"/>\n');
        if (seams) {
            shape = string.concat(
                shape, open, 'fill="none" stroke="', base, '"/>\n', open, 'fill="none" stroke="', overlay, '"/>\n'
            );
        }
        if (bytes(corners[0]).length == 0) {
            return shape;
        }
        svg.exact = true;
        int256[3] memory gx = [frame.sx[f][0], frame.sx[f][1], frame.sx[f][2]];
        int256[3] memory gy = [frame.sy[f][0], frame.sy[f][1], frame.sy[f][2]];
        _grow(gx, gy, CLIP_GROWTH);
        string memory clip = string.concat("k", LibString.toString(svg.clips++));
        svg.defs
            .p(bytes(string.concat('<clipPath id="', clip, '"><polygon points="', _points(gx, gy), '"/></clipPath>')));
        _grow(gx, gy, LAYER_GROWTH);
        // The layers overhang the clip, so none has an anti-aliased edge of
        // its own; the clip smooths the finished sum once.
        string memory layer = string.concat('<polygon points="', _points(gx, gy), '" fill="');
        string memory add = '" style="mix-blend-mode:plus-lighter"/>\n';
        shape = string.concat(
            '<g class="a">\n',
            shape,
            '</g>\n<g class="e" clip-path="url(#',
            clip,
            ')">\n',
            string.concat(layer, corners[0], '"/>\n', layer, corners[1], add, layer, corners[2], add),
            "</g>\n"
        );
    }

    /// @dev Which faces, by draw order, can be ordered wrongly whole: those
    ///      overlapping another on screen over a shared span of depth. Faces
    ///      sharing a vertex are taken not to cross, as neighbours on a closed
    ///      surface do not. Bounding boxes rule most pairs out cheaply; the
    ///      rest are tested triangle against triangle.
    function _conflicts(EngineFrame memory frame, uint256[3][] memory meshFaces)
        private
        pure
        returns (bool[] memory cut)
    {
        uint256 n = frame.order.length;
        cut = new bool[](n);
        int256[6][] memory box = new int256[6][](n);
        for (uint256 i; i < n; ++i) {
            uint256 f = frame.order[i];
            box[i] = [
                _min3(frame.sx[f]),
                _max3(frame.sx[f]),
                _min3(frame.sy[f]),
                _max3(frame.sy[f]),
                _min3(frame.depth[f]),
                _max3(frame.depth[f])
            ];
        }
        for (uint256 i; i < n; ++i) {
            for (uint256 j = i + 1; j < n; ++j) {
                if (
                    box[i][0] < box[j][1] && box[j][0] < box[i][1] && box[i][2] < box[j][3] && box[j][2] < box[i][3]
                        && box[i][4] < box[j][5] && box[j][4] < box[i][5]
                        && !_shareVertex(meshFaces[frame.order[i]], meshFaces[frame.order[j]])
                        && _overlap(frame, frame.order[i], frame.order[j])
                ) {
                    cut[i] = true;
                    cut[j] = true;
                }
            }
        }
    }

    /// @dev Whether two projected faces overlap by more than `OVERLAP_MARGIN`
    ///      across every edge of either: faces that only touch, or cross by
    ///      less, cannot be ordered visibly wrong.
    function _overlap(EngineFrame memory frame, uint256 f, uint256 g) private pure returns (bool) {
        for (uint256 side; side < 2; ++side) {
            (uint256 a, uint256 b) = side == 0 ? (f, g) : (g, f);
            for (uint256 k; k < 3; ++k) {
                uint256 j = (k + 1) % 3;
                int256 nx = frame.sy[a][j] - frame.sy[a][k];
                int256 ny = frame.sx[a][k] - frame.sx[a][j];
                (int256 loA, int256 hiA) = _span(frame.sx[a], frame.sy[a], nx, ny);
                (int256 loB, int256 hiB) = _span(frame.sx[b], frame.sy[b], nx, ny);
                // The spans are scaled by the edge's length; so is the margin.
                // forge-lint: disable-next-line(unsafe-typecast)
                int256 margin = OVERLAP_MARGIN * int256(FixedPointMathLib.sqrt(uint256(nx * nx + ny * ny)));
                if (hiA - loB <= margin || hiB - loA <= margin) {
                    return false;
                }
            }
        }
        return true;
    }

    function _span(int256[3] memory x, int256[3] memory y, int256 nx, int256 ny)
        private
        pure
        returns (int256 lo, int256 hi)
    {
        lo = x[0] * nx + y[0] * ny;
        hi = lo;
        for (uint256 k = 1; k < 3; ++k) {
            int256 v = x[k] * nx + y[k] * ny;
            if (v < lo) {
                lo = v;
            }
            if (v > hi) {
                hi = v;
            }
        }
    }

    function _shareVertex(uint256[3] memory a, uint256[3] memory b) private pure returns (bool) {
        for (uint256 k; k < 3; ++k) {
            if (a[k] == b[0] || a[k] == b[1] || a[k] == b[2]) {
                return true;
            }
        }
        return false;
    }

    function _min3(int256[3] memory v) private pure returns (int256) {
        int256 m = v[0] < v[1] ? v[0] : v[1];
        return v[2] < m ? v[2] : m;
    }

    function _max3(int256[3] memory v) private pure returns (int256) {
        int256 m = v[0] > v[1] ? v[0] : v[1];
        return v[2] > m ? v[2] : m;
    }

    /// @dev Face `i` of the draw order, keyed whole by the depth at its centre
    ///      or, cut into `n` rows of `n * n` pieces, keyed whole by its
    ///      farthest corner and piece by piece by each piece's centre.
    function _facePieceKeys(
        uint256[] memory keys,
        uint256 count,
        EngineFrame memory frame,
        uint256 i,
        int256 piece,
        uint256 cap
    ) private pure returns (uint256) {
        uint256 f = frame.order[i];
        int256[3] memory x = frame.sx[f];
        int256[3] memory y = frame.sy[f];
        uint256 n = 1;
        for (uint256 k; k < 3 && piece != 0; ++k) {
            uint256 m = _pieces(x[(k + 1) % 3] - x[k], y[(k + 1) % 3] - y[k], piece, cap);
            if (m > n) {
                n = m;
            }
        }
        int256[3] memory z = frame.depth[f];
        int256 whole = (z[0] + z[1] + z[2]) / 3;
        if (n > 1) {
            whole = z[0] > z[1] ? z[0] : z[1];
            whole = z[2] > whole ? z[2] : whole;
        }
        // forge-lint: disable-next-line(unsafe-typecast)
        keys[count++] = (uint256(DEPTH_OFFSET - whole) << 64) | (i << 16) | (WHOLE << 4) | n;
        int256 thirds = int256(3 * n);
        for (uint256 cell; n > 1 && cell < n * n; ++cell) {
            (uint256 r, uint256 c, bool up) = _cell(cell, n);
            int256 u = int256(3 * r + (up ? 1 : 2));
            int256 v = int256(3 * c + (up ? 1 : 2));
            int256 depth = z[0] + ((z[1] - z[0]) * u + (z[2] - z[0]) * v) / thirds;
            // forge-lint: disable-next-line(unsafe-typecast)
            keys[count++] = (uint256(DEPTH_OFFSET - depth) << 64) | (i << 16) | ((cell + 1) << 4) | n;
        }
        return count;
    }

    /// @dev Cell `cell` of a face cut into `n` rows: row `r` from the first
    ///      corner toward the second holds `n - r` cells pointing like the
    ///      face, then `n - r - 1` pointing the other way, `c` along the row.
    function _cell(uint256 cell, uint256 n) private pure returns (uint256 r, uint256 c, bool up) {
        while (cell >= 2 * (n - r) - 1) {
            cell -= 2 * (n - r) - 1;
            ++r;
        }
        up = cell < n - r;
        c = up ? cell : cell - (n - r);
    }

    function _piecePoints(EngineFrame memory frame, uint256 f, uint256 cell, uint256 n)
        private
        pure
        returns (string memory)
    {
        (uint256 r, uint256 c, bool up) = _cell(cell, n);
        uint256[3] memory rs = up ? [r, r + 1, r] : [r + 1, r + 1, r];
        uint256[3] memory cs = up ? [c, c, c + 1] : [c, c + 1, c + 1];
        int256[3] memory x = frame.sx[f];
        int256[3] memory y = frame.sy[f];
        int256[3] memory px;
        int256[3] memory py;
        int256 rows = int256(n);
        for (uint256 k; k < 3; ++k) {
            int256 a = int256(rs[k]);
            int256 b = int256(cs[k]);
            px[k] = x[0] + ((x[1] - x[0]) * a + (x[2] - x[0]) * b) / rows;
            py[k] = y[0] + ((y[1] - y[0]) * a + (y[2] - y[0]) * b) / rows;
        }
        _grow(px, py, CLIP_GROWTH);
        return _points(px, py);
    }

    /// @dev Pushes each edge of a piece out by `growth` tenths, scaling
    ///      it about its incentre, so neighbouring pieces overlap: every clip
    ///      edge then falls on the face's own colours, whatever was drawn
    ///      between the face and its pieces. No corner moves more than three
    ///      growths, so a sliver grows less than that along its thin sides.
    function _grow(int256[3] memory px, int256[3] memory py, int256 growth) private pure {
        int256[3] memory side;
        int256 perimeter;
        for (uint256 k; k < 3; ++k) {
            uint256 j = (k + 1) % 3;
            uint256 o = (k + 2) % 3;
            int256 dx = px[o] - px[j];
            int256 dy = py[o] - py[j];
            // forge-lint: disable-next-line(unsafe-typecast)
            side[k] = int256(FixedPointMathLib.sqrt(uint256(dx * dx + dy * dy)));
            perimeter += side[k];
        }
        int256 twiceArea = (px[1] - px[0]) * (py[2] - py[0]) - (px[2] - px[0]) * (py[1] - py[0]);
        if (twiceArea < 0) {
            twiceArea = -twiceArea;
        }
        if (perimeter == 0 || twiceArea == 0) {
            return;
        }
        int256 ix = (side[0] * px[0] + side[1] * px[1] + side[2] * px[2]) / perimeter;
        int256 iy = (side[0] * py[0] + side[1] * py[1] + side[2] * py[2]) / perimeter;
        // Inradius r = twiceArea / perimeter; the scale is (r + growth) / r.
        int256 scale = WAD + (growth * perimeter * WAD) / twiceArea;
        // At a sharp corner that scale would carry the corner far out: no
        // corner moves more than `MAX_CORNER_SHIFT` growths.
        int256 far;
        for (uint256 k; k < 3; ++k) {
            int256 d = M.length([(px[k] - ix) * WAD, (py[k] - iy) * WAD, int256(0)]) / WAD;
            if (d > far) {
                far = d;
            }
        }
        int256 cap = far == 0 ? WAD : WAD + (MAX_CORNER_SHIFT * growth * WAD) / far;
        if (scale > cap) {
            scale = cap;
        }
        for (uint256 k; k < 3; ++k) {
            px[k] = ix + ((px[k] - ix) * scale) / WAD;
            py[k] = iy + ((py[k] - iy) * scale) / WAD;
        }
    }

    /// @dev The paints of face `f`: its base layer and, when it needs one,
    ///      its overlay (empty otherwise). The blend of three corner colours
    ///      is drawn as layers:
    ///
    ///      1. The two corners whose colours differ most, `a` and `b`, span a
    ///         line in colour space. The third, `t`, is projected onto it, so
    ///         all three lie on one line and one linear gradient draws their
    ///         blend exactly.
    ///      2. What the projection dropped, `t`'s distance off that line, is
    ///         laid back on as a gradient from `t` at full strength to the
    ///         opposite edge at none.
    ///
    ///      Exact when the corner colours lie on a line, as a single light's
    ///      brightening and darkening of one colour does. Otherwise exact at
    ///      the corners and along edge `a b`, but off by up to a quarter of
    ///      `t`'s projected distance along the other two edges, so faces
    ///      sharing one of them can crease there. Such a face therefore also
    ///      gets `corners`, its exact blend, which replaces these layers
    ///      wherever the renderer can add colours.
    function _facePaints(Svg memory svg, EngineFrame memory frame, uint256 f, bool gouraud)
        private
        pure
        returns (string memory base, string memory overlay, string[3] memory corners)
    {
        int256[3] memory px = frame.sx[f];
        int256[3] memory py = frame.sy[f];
        int256[3][3] memory c = frame.colors[f];
        if (!gouraud || (_same(c[0], c[1]) && _same(c[1], c[2]))) {
            return (M.hexColor(_pack(_mean(c))), "", corners);
        }

        (uint256 a, uint256 b, uint256 t) = _widestPair(c);
        int256[3] memory ab = [c[b][0] - c[a][0], c[b][1] - c[a][1], c[b][2] - c[a][2]];
        int256 span = ab[0] * ab[0] + ab[1] * ab[1] + ab[2] * ab[2];
        // `t` is no farther from either end than they are from each other, so
        // it projects inside the segment: 0 <= k <= 1, and the projected colour
        // stays a valid colour.
        int256 k =
            (((c[t][0] - c[a][0]) * ab[0] + (c[t][1] - c[a][1]) * ab[1] + (c[t][2] - c[a][2]) * ab[2]) * WAD) / span;

        int256[3][3] memory line;
        line[a] = c[a];
        line[b] = c[b];
        for (uint256 i; i < 3; ++i) {
            line[t][i] = c[a][i] + (ab[i] * k + WAD / 2) / WAD;
        }
        int256[3] memory field;
        field[b] = WAD;
        field[t] = k;

        Ramp memory r = _ramp(px, py, field);
        if (r.ok && !_same(line[r.lo], line[r.hi])) {
            string memory id = _faceGradient(
                svg,
                [px[r.lo], py[r.lo], r.ux, r.uy, r.span],
                string.concat('stop-color="', M.hexColor(_pack(line[r.lo])), '"'),
                string.concat('stop-color="', M.hexColor(_pack(line[r.hi])), '"')
            );
            base = string.concat("url(#", id, ")");
        } else {
            base = M.hexColor(_pack(_mean(line)));
        }
        if (_offBy(c[t], line[t]) >= OVERLAY_THRESHOLD) {
            string memory stop = string.concat('stop-color="', M.hexColor(_pack(c[t])), '"');
            overlay = _towardEdge(svg, px, py, [a, b, t], stop, string.concat(stop, ' stop-opacity="0"'));
            if (bytes(overlay).length != 0) {
                corners = _cornerPaints(svg, px, py, c);
            }
        }
    }

    /// @dev The exact blend of three corner colours, as three layers to be
    ///      added: each runs from its corner's colour to black on the opposite
    ///      edge, which is that corner's colour times its barycentric weight.
    ///      The weights sum to one everywhere, so the sum is the blend itself.
    function _cornerPaints(Svg memory svg, int256[3] memory px, int256[3] memory py, int256[3][3] memory c)
        private
        pure
        returns (string[3] memory corners)
    {
        for (uint256 k; k < 3; ++k) {
            corners[k] = _towardEdge(
                svg,
                px,
                py,
                [(k + 1) % 3, (k + 2) % 3, k],
                string.concat('stop-color="', M.hexColor(_pack(c[k])), '"'),
                'stop-color="#000000"'
            );
        }
    }

    /// @dev A gradient from `stop0` on corner `t` straight toward the
    ///      opposite edge `a b`, reaching `stop1` on it: it follows the
    ///      barycentric weight of `t`. Empty when `t` lies on that edge.
    function _towardEdge(
        Svg memory svg,
        int256[3] memory px,
        int256[3] memory py,
        uint256[3] memory abt,
        string memory stop0,
        string memory stop1
    ) private pure returns (string memory) {
        (uint256 a, uint256 b, uint256 t) = (abt[0], abt[1], abt[2]);
        // The edge's normal, turned to point from `t` toward the edge.
        int256[3] memory n = M.normalize([py[a] - py[b], px[b] - px[a], int256(0)]);
        int256 dist = (px[a] - px[t]) * n[0] + (py[a] - py[t]) * n[1];
        if (dist < 0) {
            (n[0], n[1], dist) = (-n[0], -n[1], -dist);
        }
        if (dist == 0) {
            return "";
        }
        return string.concat("url(#", _faceGradient(svg, [px[t], py[t], n[0], n[1], dist], stop0, stop1), ")");
    }

    /// @dev Each edge in the colours of its two ends, cut into pieces that
    ///      are ordered by depth among all the pieces of all the edges. The
    ///      pieces of an edge share its paint: a gradient laid along the whole
    ///      edge colours each piece where it lies. An edge shared by two faces
    ///      is drawn by both.
    function _emitWireframe(Svg memory svg, EngineFrame memory frame, bool gouraud, int256 piece, uint256 cap)
        private
        pure
    {
        uint256 faces = frame.order.length;
        string[] memory paints = new string[](faces * 3);
        uint256[] memory keys = new uint256[](faces * 3 * cap);
        uint256 count;
        for (uint256 edge; edge < faces * 3; ++edge) {
            uint256 f = frame.order[edge / 3];
            uint256 k = edge % 3;
            paints[edge] = _edgePaint(svg, frame, f, k, (k + 1) % 3, gouraud);
            count = _pieceKeys(keys, count, frame, edge, piece, cap);
        }
        _sort(keys, count);
        for (uint256 i; i < count; ++i) {
            uint256 edge = (keys[i] >> 8) & 0xFFFFFFFFFFFF;
            _emitPiece(svg, frame, edge, (keys[i] >> 4) & 0xF, keys[i] & 0xF, paints[edge]);
        }
    }

    /// @dev Keys the pieces of `edge` by depth at each piece's middle.
    function _pieceKeys(
        uint256[] memory keys,
        uint256 count,
        EngineFrame memory frame,
        uint256 edge,
        int256 piece,
        uint256 cap
    ) private pure returns (uint256) {
        uint256 f = frame.order[edge / 3];
        uint256 k = edge % 3;
        uint256 j = (k + 1) % 3;
        uint256 pieces = _pieces(frame.sx[f][j] - frame.sx[f][k], frame.sy[f][j] - frame.sy[f][k], piece, cap);
        int256 zk = frame.depth[f][k];
        int256 zj = frame.depth[f][j];
        int256 twice = int256(2 * pieces);
        for (uint256 q; q < pieces; ++q) {
            int256 mid = (zk * (twice - int256(2 * q + 1)) + zj * int256(2 * q + 1)) / twice;
            // forge-lint: disable-next-line(unsafe-typecast)
            keys[count++] = (uint256(DEPTH_OFFSET - mid) << 64) | (edge << 8) | (q << 4) | pieces;
        }
        return count;
    }

    /// @dev How many pieces of at most `piece` tenths cover a run of (dx, dy),
    ///      at most `cap`; one when `piece` is zero.
    function _pieces(int256 dx, int256 dy, int256 piece, uint256 cap) private pure returns (uint256 n) {
        if (piece == 0) {
            return 1;
        }
        // forge-lint: disable-next-line(unsafe-typecast)
        n = FixedPointMathLib.sqrt(uint256(dx * dx + dy * dy)) / uint256(piece) + 1;
        if (n > cap) {
            n = cap;
        }
    }

    /// @dev Sorts the first `count` keys and trims the array to them.
    function _sort(uint256[] memory keys, uint256 count) private pure {
        assembly ("memory-safe") {
            mstore(keys, count)
        }
        LibSort.sort(keys);
    }

    /// @dev `edge` counts three per drawn face, in draw order.
    function _emitPiece(
        Svg memory svg,
        EngineFrame memory frame,
        uint256 edge,
        uint256 q,
        uint256 pieces,
        string memory paint
    ) private pure {
        uint256 f = frame.order[edge / 3];
        uint256 k = edge % 3;
        uint256 j = (k + 1) % 3;
        int256 x0 = frame.sx[f][k];
        int256 y0 = frame.sy[f][k];
        int256 dx = frame.sx[f][j] - x0;
        int256 dy = frame.sy[f][j] - y0;
        int256 n = int256(pieces);
        int256 a = int256(q);
        svg.fills
            .p(
                bytes(
                    string.concat(
                        '<line x1="',
                        M.tenths(x0 + (dx * a) / n),
                        '" y1="',
                        M.tenths(y0 + (dy * a) / n),
                        '" x2="',
                        M.tenths(x0 + (dx * (a + 1)) / n),
                        '" y2="',
                        M.tenths(y0 + (dy * (a + 1)) / n),
                        '" stroke="',
                        paint,
                        '"/>\n'
                    )
                )
            );
    }

    function _edgePaint(Svg memory svg, EngineFrame memory frame, uint256 f, uint256 k, uint256 j, bool gouraud)
        private
        pure
        returns (string memory)
    {
        int256[3][3] memory c = frame.colors[f];
        if (!gouraud || _same(c[k], c[j])) {
            return M.hexColor(_pack(gouraud ? c[k] : _mean(c)));
        }
        string memory id = _gradient(
            svg,
            [frame.sx[f][k], frame.sy[f][k], frame.sx[f][j], frame.sy[f][j]],
            string.concat('stop-color="', M.hexColor(_pack(c[k])), '"'),
            string.concat('stop-color="', M.hexColor(_pack(c[j])), '"')
        );
        return string.concat("url(#", id, ")");
    }

    /// @dev A gradient across a face, from `ramp[0..1]` (tenths) along the
    ///      unit direction `ramp[2..3]` (WAD), reaching its end colour
    ///      `ramp[4]` further on (WAD-scaled tenths). The vector itself runs
    ///      the full reach, with the ramp's end as a stop offset: written in
    ///      tenths, a vector as short as a thin face is wide would carry its
    ///      rounding into the ramp's angle, and across the face's length into
    ///      its colours.
    function _faceGradient(Svg memory svg, int256[5] memory ramp, string memory stop0, string memory stop1)
        private
        pure
        returns (string memory id)
    {
        int256 reach = svg.reach;
        if (ramp[4] / WAD >= reach) {
            reach = ramp[4] / WAD + 1;
        }
        id = string.concat("g", LibString.toString(svg.gradients++));
        svg.defs
            .p(
                bytes(
                    string.concat(
                        '<linearGradient id="',
                        id,
                        '" gradientUnits="userSpaceOnUse" x1="',
                        M.tenths(ramp[0]),
                        '" y1="',
                        M.tenths(ramp[1]),
                        '" x2="',
                        M.tenths(ramp[0] + (ramp[2] * reach) / WAD),
                        '" y2="',
                        M.tenths(ramp[1] + (ramp[3] * reach) / WAD),
                        '"><stop offset="0" ',
                        stop0,
                        '/><stop offset="',
                        M.decimal(ramp[4] / reach, 6),
                        '" ',
                        stop1,
                        "/></linearGradient>"
                    )
                )
            );
    }

    /// @dev Endpoints in tenths.
    function _gradient(Svg memory svg, int256[4] memory ends, string memory stop0, string memory stop1)
        private
        pure
        returns (string memory id)
    {
        id = string.concat("g", LibString.toString(svg.gradients++));
        svg.defs
            .p(
                bytes(
                    string.concat(
                        '<linearGradient id="',
                        id,
                        '" gradientUnits="userSpaceOnUse" x1="',
                        M.tenths(ends[0]),
                        '" y1="',
                        M.tenths(ends[1]),
                        '" x2="',
                        M.tenths(ends[2]),
                        '" y2="',
                        M.tenths(ends[3]),
                        '"><stop offset="0" ',
                        stop0,
                        '/><stop offset="1" ',
                        stop1,
                        "/></linearGradient>"
                    )
                )
            );
    }

    /// @dev The field `t = a*x + b*y + c` through the three corners varies
    ///      along `(a, b)`. Projecting the corners onto that direction finds
    ///      the two where the field is lowest and highest, and the distance
    ///      between them. `ok` is false when the face is degenerate on screen.
    function _ramp(int256[3] memory px, int256[3] memory py, int256[3] memory t) private pure returns (Ramp memory r) {
        int256 det = (px[1] - px[0]) * (py[2] - py[0]) - (px[2] - px[0]) * (py[1] - py[0]);
        if (det == 0) {
            return r;
        }
        int256 a = ((t[1] - t[0]) * (py[2] - py[0]) - (t[2] - t[0]) * (py[1] - py[0])) / det;
        int256 b = ((px[1] - px[0]) * (t[2] - t[0]) - (px[2] - px[0]) * (t[1] - t[0])) / det;
        int256[3] memory g = M.normalize([a, b, int256(0)]);
        int256 sLo = px[0] * g[0] + py[0] * g[1];
        int256 sHi = sLo;
        for (uint256 k = 1; k < 3; ++k) {
            int256 s = px[k] * g[0] + py[k] * g[1];
            if (s < sLo) {
                sLo = s;
                r.lo = k;
            }
            if (s > sHi) {
                sHi = s;
                r.hi = k;
            }
        }
        // Over the widest pair the field runs from 0 to 1 and the face is not
        // degenerate, so the lowest and highest corners always differ.
        r.ok = true;
        r.ux = g[0];
        r.uy = g[1];
        r.span = sHi - sLo;
    }

    function _points(int256[3] memory px, int256[3] memory py) private pure returns (string memory) {
        return string.concat(
            M.tenths(px[0]),
            ",",
            M.tenths(py[0]),
            " ",
            M.tenths(px[1]),
            ",",
            M.tenths(py[1]),
            " ",
            M.tenths(px[2]),
            ",",
            M.tenths(py[2])
        );
    }

    // --- helpers -------------------------------------------------------------

    function _widestPair(int256[3][3] memory c) private pure returns (uint256 a, uint256 b, uint256 t) {
        int256 d01 = _dist2(c[0], c[1]);
        int256 d12 = _dist2(c[1], c[2]);
        int256 d20 = _dist2(c[2], c[0]);
        if (d01 >= d12 && d01 >= d20) {
            return (0, 1, 2);
        }
        if (d12 >= d20) {
            return (1, 2, 0);
        }
        return (2, 0, 1);
    }

    function _dist2(int256[3] memory x, int256[3] memory y) private pure returns (int256) {
        int256 r = x[0] - y[0];
        int256 g = x[1] - y[1];
        int256 b = x[2] - y[2];
        return r * r + g * g + b * b;
    }

    function _offBy(int256[3] memory x, int256[3] memory y) private pure returns (int256 m) {
        for (uint256 i; i < 3; ++i) {
            int256 d = x[i] > y[i] ? x[i] - y[i] : y[i] - x[i];
            if (d > m) {
                m = d;
            }
        }
    }

    function _same(int256[3] memory x, int256[3] memory y) private pure returns (bool) {
        return x[0] == y[0] && x[1] == y[1] && x[2] == y[2];
    }

    function _mean(int256[3][3] memory c) private pure returns (int256[3] memory m) {
        for (uint256 i; i < 3; ++i) {
            m[i] = (c[0][i] + c[1][i] + c[2][i] + 1) / 3;
        }
    }

    function _pack(int256[3] memory c) private pure returns (uint32) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint32((uint256(c[0]) << 16) | (uint256(c[1]) << 8) | uint256(c[2]));
    }
}
