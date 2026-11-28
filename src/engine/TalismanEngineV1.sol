// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {LibSort} from "solady/utils/LibSort.sol";
import {TalismanEngineHtmlV1} from "./TalismanEngineHtmlV1.sol";
import {TalismanEngineSvgV1} from "./TalismanEngineSvgV1.sol";
import {TalismanEngineMath as M} from "./TalismanEngineMath.sol";
import {
    Background,
    BackgroundKind,
    ColorMode,
    CullFace,
    EngineCamera,
    EngineFrame,
    EngineLight,
    EngineMesh,
    EngineScene,
    EngineShading,
    EngineStyle,
    LightKind,
    NormalMode,
    Projection,
    Sidedness,
    ViewerOptions
} from "./TalismanEngineTypes.sol";

/// @title TalismanEngineV1
/// @notice A general-purpose on-chain 3D engine: draws a lit triangle mesh as
///         an SVG image or as an interactive HTML viewer.
/// @dev Validates, culls, projects, lights and sorts; the image is written by
///      {TalismanEngineSvgV1} and the viewer page by {TalismanEngineHtmlV1}.
///      Faces are lit at their corners and blended across (Gouraud shading).
///      The image draws the blend exactly by adding one gradient per corner,
///      and keeps a two-layer approximation for renderers that cannot add
///      colours; the viewer draws it exactly. Overlaps resolve by painter's
///      order, farthest face first.
contract TalismanEngineV1 {
    int256 private constant WAD = 1e18;

    /// @dev Screen coordinates are kept in tenths of a pixel.
    int256 private constant TENTHS = 10;
    /// @dev Lifts depths clear of zero so they sort as unsigned keys.
    int256 private constant DEPTH_OFFSET = 1e40;
    /// @dev The largest `maxPieces` a style may set. A sort key holds a
    ///      piece count, and an edge's piece number, in four bits, and a face's
    ///      piece number (its whole drawing counted as one more) in eight.
    uint256 private constant MAX_PIECES = 15;
    uint16 private constant MAX_SIZE = 8192;

    /// @notice The HTML writer given at deployment holds no code.
    error InvalidHtmlWriter();
    /// @notice The SVG writer given at deployment holds no code.
    error InvalidSvgWriter();
    /// @notice A face names a vertex the mesh does not have.
    /// @param face The face's index.
    error FaceIndexOutOfRange(uint256 face);
    /// @notice The mesh holds a different number of colours than its colour mode needs.
    /// @param expected One per face or one per vertex.
    /// @param actual The number given.
    error ColorCountMismatch(uint256 expected, uint256 actual);
    /// @notice The mesh holds a different number of normals than its normal mode needs.
    /// @param expected None, one per face or one per vertex.
    /// @param actual The number given.
    error NormalCountMismatch(uint256 expected, uint256 actual);
    /// @notice The camera cannot see: a field of view outside 0 to 180 degrees, no line of sight, an up direction
    ///         along it, or a near distance or orthographic extent out of range.
    error InvalidCamera();
    /// @notice A directional light with no direction, or a falloff that cannot be applied.
    error InvalidLight();
    /// @notice A wrap of minus one or less, which would divide by zero.
    error InvalidShading();
    /// @notice A canvas size of zero or over 8192, a stroke width of zero where strokes are drawn, or a piece cap
    ///         over 15, or of zero while faces are cut.
    error InvalidStyle();

    // forge-lint: disable-start(screaming-snake-case-immutable)
    /// @notice The contract that writes the HTML viewer.
    TalismanEngineHtmlV1 public immutable html;
    /// @notice The contract that writes the SVG image.
    TalismanEngineSvgV1 public immutable svg;

    // forge-lint: disable-end(screaming-snake-case-immutable)

    /// @param htmlWriter The deployed {TalismanEngineHtmlV1}.
    /// @param svgWriter The deployed {TalismanEngineSvgV1}.
    constructor(TalismanEngineHtmlV1 htmlWriter, TalismanEngineSvgV1 svgWriter) {
        if (address(htmlWriter).code.length == 0) {
            revert InvalidHtmlWriter();
        }
        if (address(svgWriter).code.length == 0) {
            revert InvalidSvgWriter();
        }
        html = htmlWriter;
        svg = svgWriter;
    }

    // --- defaults ------------------------------------------------------------

    /**
     * @notice A camera four units out on +z, looking at the origin with a 35 degree field of view.
     * @return The default camera.
     */
    function defaultCamera() public pure returns (EngineCamera memory) {
        return EngineCamera({
            eye: [int256(0), 0, 4e18],
            target: [int256(0), 0, 0],
            up: [int256(0), 1e18, 0],
            projection: Projection.Perspective,
            fov: 35e18,
            extent: 1e18,
            near: 1e16
        });
    }

    /**
     * @notice A white directional light shining down and away from the upper left.
     * @return The default light.
     */
    function defaultLight() public pure returns (EngineLight memory) {
        return EngineLight({
            kind: LightKind.Directional, vector: [int256(5e17), -7e17, -5e17], falloffDistance: 0, falloffMax: WAD
        });
    }

    /**
     * @notice A matte surface with a soft white highlight, lit from both sides.
     * @return The default shading.
     */
    function defaultShading() public pure returns (EngineShading memory) {
        return EngineShading({
            sidedness: Sidedness.TwoSided,
            emission: 25e16,
            diffuse: 75e16,
            wrap: 0,
            lightColor: 0xFFFFFF,
            ambientLight: 0,
            diffuseLight: 0,
            specular: 25e16,
            shininess: 24,
            rim: 0,
            rimPower: 3,
            highlightColor: 0xFFFFFF,
            highlightTint: 0,
            highlightOver: true
        });
    }

    /**
     * @notice A 512 pixel square on black: back faces culled, faces blended, seams closed, overlaps ordered in 64 pixel pieces.
     * @return The default style.
     */
    function defaultStyle() public pure returns (EngineStyle memory) {
        return EngineStyle({
            size: 512,
            background: Background({kind: BackgroundKind.Solid, top: 0x000000, bottom: 0x000000}),
            cull: CullFace.Back,
            gouraud: true,
            seams: true,
            wireframe: false,
            strokeWidth: 10,
            pieceSize: 64,
            maxPieces: 8,
            invert: false
        });
    }

    /**
     * @notice A viewer that can be dragged and spins slowly on its own.
     * @return The default viewer options.
     */
    function defaultViewer() public pure returns (ViewerOptions memory) {
        return ViewerOptions({
            orbit: true,
            autoRotate: true,
            spinSpeed: 300,
            spinStallMs: 0,
            spinEaseMs: 0,
            depthTest: true,
            preserveDrawingBuffer: false,
            inspector: false
        });
    }

    /**
     * @notice A complete scene for a mesh on the default settings, with the camera framing the whole mesh.
     * @param mesh The mesh to frame.
     * @return scene The framed scene.
     * @dev The camera looks at the centre of the mesh's bounding box from the upper front right; the light shines
     *      from over the camera's left shoulder.
     */
    function frameScene(EngineMesh memory mesh) public pure returns (EngineScene memory scene) {
        scene.mesh = mesh;
        scene.camera = defaultCamera();
        scene.light = defaultLight();
        scene.shading = defaultShading();

        (int256[3] memory center, int256 radius) = _bounds(mesh.vertices);
        if (radius == 0) {
            radius = WAD;
        }
        // At 35 degrees, 3.6 radii keeps the bounding sphere inside the frame.
        int256 distance = (radius * 36) / 10;
        int256[3] memory dir = M.normalize([int256(6e17), 4e17, 8e17]);
        scene.camera.target = center;
        scene.camera.eye = M.add(center, M.scale(dir, distance));
        scene.camera.near = distance / 100;
        scene.light.vector = M.normalize([int256(3e17) - dir[0], -dir[1] - 3e17, -dir[2]]);
    }

    // --- outputs -------------------------------------------------------------

    /**
     * @notice Draws a scene as an SVG image.
     * @param scene The mesh, camera, light and shading.
     * @param style How the image is drawn.
     * @return The `<svg ...>` document.
     * @dev Reverts with one of the errors above when the scene or style is invalid.
     */
    function renderSvg(EngineScene memory scene, EngineStyle memory style) public view returns (string memory) {
        _validate(scene, style);
        return svg.renderSvg(_frame(scene, style), style, scene.mesh.faces);
    }

    /**
     * @notice Draws a scene as a self-contained HTML viewer that can be turned by dragging.
     * @param scene The mesh, camera, light and shading.
     * @param style How the scene is drawn.
     * @param viewer How the viewer behaves.
     * @return The HTML document.
     * @dev The page holds the scene as data and draws it with the viewer script, which lights and projects exactly as
     *      {renderSvg} does, in floating point.
     */
    function renderHtml(EngineScene memory scene, EngineStyle memory style, ViewerOptions memory viewer)
        public
        view
        returns (string memory)
    {
        _validate(scene, style);
        return html.renderHtml(scene, style, viewer);
    }

    /**
     * @notice The lit colour at each corner of each face, as the image and the viewer draw them.
     * @param scene The mesh, camera, light and shading.
     * @return corners Per face, the 0xRRGGBB colour at each of its three corners.
     * @dev Every face is lit, including faces a style would cull.
     */
    function shadeCorners(EngineScene memory scene) public pure returns (uint32[3][] memory corners) {
        _validateScene(scene);
        Basis memory basis = _basis(scene.camera);
        uint256 n = scene.mesh.faces.length;
        corners = new uint32[3][](n);
        for (uint256 f; f < n; ++f) {
            int256[3][3] memory c = _shadeFace(scene, basis, f);
            for (uint256 k; k < 3; ++k) {
                corners[f][k] = _pack(c[k]);
            }
        }
    }

    // --- validation ----------------------------------------------------------

    function _validate(EngineScene memory scene, EngineStyle memory style) private pure {
        _validateScene(scene);
        if (style.size == 0 || style.size > MAX_SIZE) {
            revert InvalidStyle();
        }
        if ((style.wireframe || style.seams) && style.strokeWidth == 0) {
            revert InvalidStyle();
        }
        if (style.maxPieces > MAX_PIECES || (style.pieceSize != 0 && style.maxPieces == 0)) {
            revert InvalidStyle();
        }
    }

    function _validateScene(EngineScene memory scene) private pure {
        EngineMesh memory mesh = scene.mesh;
        uint256 vertexCount = mesh.vertices.length;
        for (uint256 f; f < mesh.faces.length; ++f) {
            uint256[3] memory face = mesh.faces[f];
            if (face[0] >= vertexCount || face[1] >= vertexCount || face[2] >= vertexCount) {
                revert FaceIndexOutOfRange(f);
            }
        }
        uint256 expected = mesh.colorMode == ColorMode.PerFace ? mesh.faces.length : vertexCount;
        if (mesh.colors.length != expected) {
            revert ColorCountMismatch(expected, mesh.colors.length);
        }
        expected = mesh.normalMode == NormalMode.Geometric
            ? 0
            : (mesh.normalMode == NormalMode.PerFace ? mesh.faces.length : vertexCount);
        if (mesh.normals.length != expected) {
            revert NormalCountMismatch(expected, mesh.normals.length);
        }

        EngineCamera memory cam = scene.camera;
        if (cam.projection == Projection.Perspective) {
            if (cam.fov <= 0 || cam.fov >= 180e18 || cam.near <= 0) {
                revert InvalidCamera();
            }
        } else if (cam.extent <= 0 || cam.near < 0) {
            revert InvalidCamera();
        }
        int256[3] memory forward = M.normalize(M.sub(cam.target, cam.eye));
        if (M.length(forward) == 0 || M.length(M.cross(forward, M.normalize(cam.up))) == 0) {
            revert InvalidCamera();
        }

        EngineLight memory light = scene.light;
        if (light.kind == LightKind.Directional && M.length(light.vector) == 0) {
            revert InvalidLight();
        }
        if (light.falloffDistance < 0 || (light.falloffDistance > 0 && light.falloffMax <= 0)) {
            revert InvalidLight();
        }
        if (scene.shading.wrap <= -WAD) {
            revert InvalidShading();
        }
    }

    // --- camera --------------------------------------------------------------

    /// @dev The camera's right, up and forward axes, and the focal length.
    struct Basis {
        int256[3] eye;
        int256[3] right;
        int256[3] up;
        int256[3] forward;
        int256 focal;
        bool perspective;
    }

    function _basis(EngineCamera memory cam) private pure returns (Basis memory b) {
        b.eye = cam.eye;
        b.forward = M.normalize(M.sub(cam.target, cam.eye));
        b.right = M.normalize(M.cross(b.forward, M.normalize(cam.up)));
        b.up = M.cross(b.right, b.forward);
        b.perspective = cam.projection == Projection.Perspective;
        b.focal = b.perspective ? M.focalLength(cam.fov) : WAD;
    }

    function _toCamera(Basis memory b, int256[3] memory p) private pure returns (int256[3] memory) {
        int256[3] memory d = M.sub(p, b.eye);
        return [M.dot(d, b.right), M.dot(d, b.up), M.dot(d, b.forward)];
    }

    // --- frame ---------------------------------------------------------------

    /// @dev Culls, clips at the near distance, projects, lights and sorts.
    function _frame(EngineScene memory scene, EngineStyle memory style)
        private
        pure
        returns (EngineFrame memory frame)
    {
        Basis memory basis = _basis(scene.camera);
        uint256 n = scene.mesh.faces.length;

        frame.sx = new int256[3][](n);
        frame.sy = new int256[3][](n);
        frame.depth = new int256[3][](n);
        frame.colors = new int256[3][3][](n);
        uint256[] memory keys = new uint256[](n);
        uint256 count;

        for (uint256 f; f < n; ++f) {
            (bool drawn, int256 depthSum) = _placeFace(frame, scene, basis, style, f);
            if (drawn) {
                frame.colors[f] = _shadeFace(scene, basis, f);
                // Ascending keys draw the largest depth, the farthest face, first.
                // forge-lint: disable-next-line(unsafe-typecast)
                keys[count++] = (uint256(DEPTH_OFFSET - depthSum) << 32) | f;
            }
        }
        assembly ("memory-safe") {
            mstore(keys, count)
        }
        LibSort.sort(keys);
        for (uint256 i; i < count; ++i) {
            keys[i] &= 0xFFFFFFFF;
        }
        frame.order = keys;
    }

    /// @dev Culls face `f`, clips it at the near distance and writes its
    ///      screen corners; returns whether it is drawn and its summed depth.
    function _placeFace(
        EngineFrame memory frame,
        EngineScene memory scene,
        Basis memory basis,
        EngineStyle memory style,
        uint256 f
    ) private pure returns (bool, int256 depthSum) {
        EngineMesh memory mesh = scene.mesh;
        uint256[3] memory face = mesh.faces[f];
        int256[3] memory p0 = mesh.vertices[face[0]];
        if (!_kept(basis, p0, M.faceNormal(p0, mesh.vertices[face[1]], mesh.vertices[face[2]]), style.cull)) {
            return (false, 0);
        }
        int256 half = int256(uint256(style.size)) * TENTHS / 2;
        for (uint256 k; k < 3; ++k) {
            int256[3] memory c = _toCamera(basis, mesh.vertices[face[k]]);
            if (c[2] < scene.camera.near || (basis.perspective && c[2] == 0)) {
                return (false, 0);
            }
            depthSum += c[2];
            frame.depth[f][k] = c[2];
            (frame.sx[f][k], frame.sy[f][k]) = _project(basis, scene.camera, c, half);
        }
        return (true, depthSum);
    }

    /// @dev A degenerate face has no side to show and is never drawn.
    function _kept(Basis memory b, int256[3] memory p0, int256[3] memory normal, CullFace cull)
        private
        pure
        returns (bool)
    {
        if (normal[0] == 0 && normal[1] == 0 && normal[2] == 0) {
            return false;
        }
        if (cull == CullFace.None) {
            return true;
        }
        int256 facing = b.perspective ? M.dot(M.sub(p0, b.eye), normal) : M.dot(b.forward, normal);
        bool front = facing < 0;
        return cull == CullFace.Back ? front : !front;
    }

    /// @dev Screen y runs down, so camera-space y is flipped.
    function _project(Basis memory b, EngineCamera memory cam, int256[3] memory c, int256 half)
        private
        pure
        returns (int256 x, int256 y)
    {
        if (b.perspective) {
            x = half + (c[0] * b.focal / c[2]) * half / WAD;
            y = half - (c[1] * b.focal / c[2]) * half / WAD;
        } else {
            x = half + (c[0] * half) / cam.extent;
            y = half - (c[1] * half) / cam.extent;
        }
    }

    // --- shading -------------------------------------------------------------

    /// @dev Corner colours as 0..255 channels.
    function _shadeFace(EngineScene memory scene, Basis memory basis, uint256 f)
        private
        pure
        returns (int256[3][3] memory out)
    {
        EngineMesh memory mesh = scene.mesh;
        uint256[3] memory face = mesh.faces[f];
        int256[3] memory normal;
        if (mesh.normalMode == NormalMode.Geometric) {
            normal = M.faceNormal(mesh.vertices[face[0]], mesh.vertices[face[1]], mesh.vertices[face[2]]);
        } else if (mesh.normalMode == NormalMode.PerFace) {
            normal = M.normalize(mesh.normals[f]);
        }
        for (uint256 k; k < 3; ++k) {
            if (mesh.normalMode == NormalMode.PerVertex) {
                normal = M.normalize(mesh.normals[face[k]]);
            }
            uint32 base = mesh.colorMode == ColorMode.PerFace ? mesh.colors[f] : mesh.colors[face[k]];
            out[k] = _shadeCorner(scene, basis, mesh.vertices[face[k]], normal, base);
        }
    }

    /// @dev The model documented on {EngineShading}. Channels are carried in
    ///      WAD-scaled 0..255 until the final rounding.
    function _shadeCorner(
        EngineScene memory scene,
        Basis memory basis,
        int256[3] memory p,
        int256[3] memory normal,
        uint32 baseColor
    ) private pure returns (int256[3] memory out) {
        EngineShading memory sh = scene.shading;
        int256[3] memory view_ = basis.perspective ? M.normalize(M.sub(basis.eye, p)) : M.neg(basis.forward);
        int256[3] memory nrm = normal;
        if (sh.sidedness == Sidedness.TwoSided && M.dot(nrm, view_) < 0) {
            nrm = M.neg(nrm);
        }

        (int256[3] memory toLight, int256 falloff) = _toLight(scene.light, p);
        int256 nl = M.dot(nrm, toLight);
        if (sh.sidedness == Sidedness.Absolute && nl < 0) {
            nl = -nl;
        }
        int256 d = ((nl + sh.wrap) * WAD) / (WAD + sh.wrap);
        d = d < 0 ? int256(0) : (d * falloff) / WAD;

        int256 w = M.clamp01(sh.emission + (sh.diffuse * d) / WAD);
        int256 light = sh.ambientLight + (sh.diffuseLight * d) / WAD;
        int256[3] memory base = _channels(baseColor);
        int256[3] memory lc = _channels(sh.lightColor);
        int256[3] memory c;
        for (uint256 i; i < 3; ++i) {
            c[i] = base[i] * w + lc[i] * light;
        }

        int256 s = _highlight(sh, nrm, toLight, view_);
        if (s > 0) {
            int256[3] memory hc = _channels(sh.highlightColor);
            if (sh.highlightOver) {
                s = M.clamp01(s);
            }
            for (uint256 i; i < 3; ++i) {
                int256 h = hc[i] * WAD + (base[i] - hc[i]) * sh.highlightTint;
                c[i] = sh.highlightOver ? c[i] + ((h - c[i]) * s) / WAD : c[i] + (h * s) / WAD;
            }
        }
        for (uint256 i; i < 3; ++i) {
            int256 v = (c[i] + WAD / 2) / WAD;
            out[i] = v < 0 ? int256(0) : (v > 255 ? int256(255) : v);
        }
    }

    function _toLight(EngineLight memory light, int256[3] memory p)
        private
        pure
        returns (int256[3] memory dir, int256 falloff)
    {
        falloff = WAD;
        if (light.kind == LightKind.Directional) {
            return (M.normalize(M.neg(light.vector)), falloff);
        }
        int256[3] memory toLight = M.sub(light.vector, p);
        int256 dist = M.length(toLight);
        dir = M.normalize(toLight);
        if (light.falloffDistance > 0) {
            falloff = dist == 0 ? light.falloffMax : (light.falloffDistance * WAD) / dist;
            if (falloff > light.falloffMax) {
                falloff = light.falloffMax;
            }
        }
    }

    function _highlight(EngineShading memory sh, int256[3] memory nrm, int256[3] memory toLight, int256[3] memory view_)
        private
        pure
        returns (int256 s)
    {
        if (sh.specular != 0) {
            int256 nh = M.dot(nrm, M.normalize(M.add(toLight, view_)));
            if (nh > 0) {
                s += (sh.specular * M.powInt(nh, sh.shininess)) / WAD;
            }
        }
        if (sh.rim != 0) {
            int256 nv = M.dot(nrm, view_);
            if (nv < 0) {
                nv = 0;
            }
            s += (sh.rim * M.powInt(WAD - nv, sh.rimPower)) / WAD;
        }
    }

    // --- helpers -------------------------------------------------------------

    /// @dev The bounding box centre, and the farthest vertex's distance from it.
    function _bounds(int256[3][] memory verts) private pure returns (int256[3] memory center, int256 radius) {
        if (verts.length == 0) {
            return (center, 0);
        }
        int256[3] memory lo = [verts[0][0], verts[0][1], verts[0][2]];
        int256[3] memory hi = [verts[0][0], verts[0][1], verts[0][2]];
        for (uint256 i = 1; i < verts.length; ++i) {
            for (uint256 k; k < 3; ++k) {
                if (verts[i][k] < lo[k]) {
                    lo[k] = verts[i][k];
                }
                if (verts[i][k] > hi[k]) {
                    hi[k] = verts[i][k];
                }
            }
        }
        for (uint256 k; k < 3; ++k) {
            center[k] = (lo[k] + hi[k]) / 2;
        }
        for (uint256 i; i < verts.length; ++i) {
            int256 d = M.length(M.sub(verts[i], center));
            if (d > radius) {
                radius = d;
            }
        }
    }

    function _channels(uint32 rgb) private pure returns (int256[3] memory) {
        return [int256(uint256((rgb >> 16) & 0xFF)), int256(uint256((rgb >> 8) & 0xFF)), int256(uint256(rgb & 0xFF))];
    }

    function _pack(int256[3] memory c) private pure returns (uint32) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint32((uint256(c[0]) << 16) | (uint256(c[1]) << 8) | uint256(c[2]));
    }
}
