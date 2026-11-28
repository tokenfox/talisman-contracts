// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {LibString} from "solady/utils/LibString.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {TalismanEngineHtmlV1} from "../src/engine/TalismanEngineHtmlV1.sol";
import {TalismanEngineSvgV1} from "../src/engine/TalismanEngineSvgV1.sol";
import {TalismanEngineMath} from "../src/engine/TalismanEngineMath.sol";
import {TalismanEngineV1} from "../src/engine/TalismanEngineV1.sol";
import {TalismanEngineInspectorScript} from "../src/engine/TalismanEngineInspectorScript.sol";
import {TalismanEngineViewerScript} from "../src/engine/TalismanEngineViewerScript.sol";
import {
    Background,
    BackgroundKind,
    ColorMode,
    CullFace,
    EngineCamera,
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
} from "../src/engine/TalismanEngineTypes.sol";

/// @dev Exposes the math library, which is internal.
contract MathHarness {
    function normalize(int256[3] memory a) external pure returns (int256[3] memory) {
        return TalismanEngineMath.normalize(a);
    }

    function faceNormal(int256[3] memory a, int256[3] memory b, int256[3] memory c)
        external
        pure
        returns (int256[3] memory)
    {
        return TalismanEngineMath.faceNormal(a, b, c);
    }

    function powInt(int256 x, uint256 n) external pure returns (int256) {
        return TalismanEngineMath.powInt(x, n);
    }

    function clamp01(int256 x) external pure returns (int256) {
        return TalismanEngineMath.clamp01(x);
    }

    function focalLength(int256 fov) external pure returns (int256) {
        return TalismanEngineMath.focalLength(fov);
    }

    function tenths(int256 v) external pure returns (string memory) {
        return TalismanEngineMath.tenths(v);
    }

    function decimal(int256 v, uint256 places) external pure returns (string memory) {
        return TalismanEngineMath.decimal(v, places);
    }

    function hexColor(uint256 rgb) external pure returns (string memory) {
        return TalismanEngineMath.hexColor(rgb);
    }

    function cross(int256[3] memory a, int256[3] memory b) external pure returns (int256[3] memory) {
        return TalismanEngineMath.cross(a, b);
    }

    function length(int256[3] memory a) external pure returns (int256) {
        return TalismanEngineMath.length(a);
    }
}

/// @dev Shared scene builders. Most scenes look down -z from (0, 0, 4) through
///      an orthographic camera two units wide at the edge, so a point (x, y)
///      lands exactly on pixel (256 + 128x, 256 - 128y) of a 512 canvas.
abstract contract EngineFixture is Test {
    int256 internal constant WAD = 1e18;

    TalismanEngineV1 internal engine;
    TalismanEngineHtmlV1 internal htmlWriter;
    address internal script;
    address internal inspector;

    function setUp() public virtual {
        script = SSTORE2.write(bytes(TalismanEngineViewerScript.JS));
        inspector = SSTORE2.write(bytes(TalismanEngineInspectorScript.JS));
        htmlWriter = new TalismanEngineHtmlV1(script, inspector);
        engine = new TalismanEngineV1(htmlWriter, new TalismanEngineSvgV1());
    }

    /// @dev One counter-clockwise triangle in the z = 0 plane, facing +z.
    function _triangle(uint32 color) internal pure returns (EngineMesh memory mesh) {
        mesh.vertices = new int256[3][](3);
        mesh.vertices[0] = [int256(-1e18), -1e18, 0];
        mesh.vertices[1] = [int256(1e18), -1e18, 0];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.faces = new uint256[3][](1);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.colors = new uint32[](1);
        mesh.colors[0] = color;
    }

    function _orthoCamera() internal pure returns (EngineCamera memory) {
        return EngineCamera({
            eye: [int256(0), 0, 4e18],
            target: [int256(0), 0, 0],
            up: [int256(0), 1e18, 0],
            projection: Projection.Orthographic,
            fov: 35e18,
            extent: 2e18,
            near: 0
        });
    }

    /// @dev Emission only: every corner is exactly `base * emission`.
    function _unlit() internal pure returns (EngineShading memory sh) {
        sh.sidedness = Sidedness.TwoSided;
        sh.emission = WAD;
        sh.lightColor = 0xFFFFFF;
        sh.highlightColor = 0xFFFFFF;
    }

    function _headOnLight() internal pure returns (EngineLight memory) {
        return
            EngineLight({
                kind: LightKind.Directional, vector: [int256(0), 0, -1e18], falloffDistance: 0, falloffMax: WAD
            });
    }

    function _scene(EngineMesh memory mesh) internal pure returns (EngineScene memory s) {
        s.mesh = mesh;
        s.camera = _orthoCamera();
        s.light = _headOnLight();
        s.shading = _unlit();
    }

    /// @dev The default style with whole faces, built locally so it is not an
    ///      external call that `vm.expectRevert` would catch in place of the
    ///      render.
    function _style() internal pure returns (EngineStyle memory) {
        return EngineStyle({
            size: 512,
            background: Background({kind: BackgroundKind.Solid, top: 0, bottom: 0}),
            cull: CullFace.Back,
            gouraud: true,
            seams: true,
            wireframe: false,
            strokeWidth: 10,
            pieceSize: 0,
            maxPieces: 8,
            invert: false
        });
    }

    function _count(string memory s, string memory needle) internal pure returns (uint256) {
        return LibString.split(s, needle).length - 1;
    }

    function _corner(EngineScene memory s, uint256 face, uint256 k) internal view returns (uint32) {
        return engine.shadeCorners(s)[face][k];
    }

    function _assertAscii(string memory s) internal pure {
        bytes memory b = bytes(s);
        for (uint256 i; i < b.length; ++i) {
            assertLt(uint8(b[i]), 0x80);
        }
    }
}

contract TalismanEngineDefaultsTest is EngineFixture {
    function test_defaultCamera() public view {
        EngineCamera memory c = engine.defaultCamera();
        assertEq(c.eye[2], 4e18);
        assertEq(c.up[1], WAD);
        assertEq(uint256(c.projection), uint256(Projection.Perspective));
        assertEq(c.fov, 35e18);
        assertGt(c.near, 0);
    }

    function test_defaultStyle() public view {
        EngineStyle memory st = engine.defaultStyle();
        assertEq(st.pieceSize, 64);
        assertEq(st.maxPieces, 8);
        st.pieceSize = 0;
        assertEq(keccak256(abi.encode(st)), keccak256(abi.encode(_style())));
        assertEq(st.size, 512);
        assertEq(uint256(st.background.kind), uint256(BackgroundKind.Solid));
        assertEq(st.background.top, 0);
        assertEq(uint256(st.cull), uint256(CullFace.Back));
        assertTrue(st.gouraud);
        assertTrue(st.seams);
        assertFalse(st.wireframe);
        assertEq(st.strokeWidth, 10);
        assertFalse(st.invert);
    }

    function test_defaultShadingAndLight() public view {
        EngineShading memory sh = engine.defaultShading();
        assertEq(uint256(sh.sidedness), uint256(Sidedness.TwoSided));
        assertEq(sh.emission + sh.diffuse, WAD);
        assertTrue(sh.highlightOver);
        EngineLight memory l = engine.defaultLight();
        assertEq(uint256(l.kind), uint256(LightKind.Directional));
        assertLt(l.vector[1], 0);
    }

    function test_defaultViewer() public view {
        ViewerOptions memory v = engine.defaultViewer();
        assertTrue(v.orbit);
        assertTrue(v.autoRotate);
        assertEq(v.spinSpeed, 300);
        assertTrue(v.depthTest);
        assertFalse(v.preserveDrawingBuffer);
        assertFalse(v.inspector);
    }

    function test_frameScene_aimsAtBoundsCentre() public {
        EngineMesh memory mesh = _triangle(0x808080);
        for (uint256 i; i < 3; ++i) {
            mesh.vertices[i][0] += 10e18;
        }
        EngineScene memory s = engine.frameScene(mesh);
        assertEq(s.camera.target[0], 10e18);
        assertEq(s.camera.target[1], 0);
        // Radius sqrt(2) from the centre, 3.6 radii out.
        int256 dist = new MathHarness().length([s.camera.eye[0] - 10e18, s.camera.eye[1], s.camera.eye[2]]);
        int256 radius = 1414213562373095048;
        int256 expected = (radius * 36) / 10;
        assertApproxEqRel(dist, expected, 1e15);
        assertEq(s.camera.near, expected / 100);
    }

    function test_frameScene_boundsTakeEveryAxis() public view {
        EngineMesh memory mesh = _triangle(0x808080);
        mesh.vertices[0] = [int256(2e18), 3e18, 4e18];
        mesh.vertices[1] = [int256(-2e18), -3e18, -4e18];
        mesh.vertices[2] = [int256(6e18), 1e18, 0];
        EngineScene memory s = engine.frameScene(mesh);
        assertEq(s.camera.target[0], 2e18);
        assertEq(s.camera.target[1], 0);
        assertEq(s.camera.target[2], 0);
    }

    function test_frameScene_emptyMeshStillFrames() public view {
        EngineMesh memory mesh;
        EngineScene memory s = engine.frameScene(mesh);
        assertEq(s.camera.target[0], 0);
        assertGt(s.camera.near, 0);
        string memory svg = engine.renderSvg(s, _style());
        assertEq(_count(svg, "<polygon"), 0);
    }

    function test_frameScene_rendersInBothOutputs() public view {
        EngineScene memory s = engine.frameScene(_triangle(0xC04020));
        s.mesh.faces[0] = [uint256(0), 1, 2];
        EngineStyle memory st = _style();
        st.cull = CullFace.None;
        assertGt(_count(engine.renderSvg(s, st), "<polygon"), 0);
        assertTrue(LibString.startsWith(engine.renderHtml(s, st, engine.defaultViewer()), "<!DOCTYPE html>"));
    }
}

contract TalismanEngineValidationTest is EngineFixture {
    function test_constructor_rejectsMissingHtmlWriter() public {
        TalismanEngineSvgV1 svgWriter = engine.svg();
        vm.expectRevert(TalismanEngineV1.InvalidHtmlWriter.selector);
        new TalismanEngineV1(TalismanEngineHtmlV1(address(0xBEEF)), svgWriter);
    }

    function test_constructor_rejectsMissingSvgWriter() public {
        vm.expectRevert(TalismanEngineV1.InvalidSvgWriter.selector);
        new TalismanEngineV1(htmlWriter, TalismanEngineSvgV1(address(0xBEEF)));
    }

    function test_htmlWriter_rejectsMissingScript() public {
        vm.expectRevert(TalismanEngineHtmlV1.InvalidViewerScript.selector);
        new TalismanEngineHtmlV1(address(0xBEEF), inspector);
    }

    function test_htmlWriter_rejectsMissingInspector() public {
        vm.expectRevert(TalismanEngineHtmlV1.InvalidInspectorScript.selector);
        new TalismanEngineHtmlV1(script, address(0xBEEF));
    }

    function test_immutablesAreWired() public view {
        assertEq(address(engine.html()), address(htmlWriter));
        assertTrue(address(engine.svg()).code.length > 0);
        assertEq(htmlWriter.viewerScript(), script);
        assertEq(htmlWriter.inspectorScript(), inspector);
    }

    function test_faceIndexOutOfRange() public {
        for (uint256 k; k < 3; ++k) {
            EngineScene memory s = _scene(_triangle(0));
            s.mesh.faces[0][k] = 3;
            vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.FaceIndexOutOfRange.selector, 0));
            engine.renderSvg(s, _style());
        }
    }

    function test_colorCountMismatch_perFace() public {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.colors = new uint32[](2);
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.ColorCountMismatch.selector, 1, 2));
        engine.renderSvg(s, _style());
    }

    function test_colorCountMismatch_perVertex() public {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.colorMode = ColorMode.PerVertex;
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.ColorCountMismatch.selector, 3, 1));
        engine.renderSvg(s, _style());
    }

    function test_normalCountMismatch() public {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.normals = new int256[3][](1);
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.NormalCountMismatch.selector, 0, 1));
        engine.renderSvg(s, _style());

        s.mesh.normalMode = NormalMode.PerVertex;
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.NormalCountMismatch.selector, 3, 1));
        engine.renderSvg(s, _style());

        s.mesh.normalMode = NormalMode.PerFace;
        s.mesh.normals = new int256[3][](0);
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.NormalCountMismatch.selector, 1, 0));
        engine.renderSvg(s, _style());
    }

    function test_invalidCamera_perspective() public {
        EngineScene memory s = _scene(_triangle(0));
        s.camera.projection = Projection.Perspective;
        s.camera.near = 1e16;

        s.camera.fov = 0;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());

        s.camera.fov = 180e18;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());

        s.camera.fov = 35e18;
        s.camera.near = 0;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());
    }

    function test_invalidCamera_orthographic() public {
        EngineScene memory s = _scene(_triangle(0));
        s.camera.extent = 0;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());

        s.camera.extent = WAD;
        s.camera.near = -1;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());
    }

    function test_invalidCamera_degenerateBasis() public {
        EngineScene memory s = _scene(_triangle(0));
        s.camera.target = s.camera.eye;
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());

        s = _scene(_triangle(0));
        s.camera.up = [int256(0), 0, 1e18];
        vm.expectRevert(TalismanEngineV1.InvalidCamera.selector);
        engine.renderSvg(s, _style());
    }

    function test_invalidLight() public {
        EngineScene memory s = _scene(_triangle(0));
        s.light.vector = [int256(0), 0, 0];
        vm.expectRevert(TalismanEngineV1.InvalidLight.selector);
        engine.renderSvg(s, _style());

        s = _scene(_triangle(0));
        s.light.falloffDistance = -1;
        vm.expectRevert(TalismanEngineV1.InvalidLight.selector);
        engine.renderSvg(s, _style());

        s.light.falloffDistance = WAD;
        s.light.falloffMax = 0;
        vm.expectRevert(TalismanEngineV1.InvalidLight.selector);
        engine.renderSvg(s, _style());
    }

    function test_pointLightAtOriginIsValid() public view {
        EngineScene memory s = _scene(_triangle(0x808080));
        s.light.kind = LightKind.Point;
        s.light.vector = [int256(0), 0, 0];
        engine.renderSvg(s, _style());
    }

    function test_invalidShading() public {
        EngineScene memory s = _scene(_triangle(0));
        s.shading.wrap = -WAD;
        vm.expectRevert(TalismanEngineV1.InvalidShading.selector);
        engine.renderSvg(s, _style());
    }

    function test_invalidStyle() public {
        EngineScene memory s = _scene(_triangle(0));
        EngineStyle memory st = _style();
        st.size = 0;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st.size = 8193;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st = _style();
        st.strokeWidth = 0;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st.seams = false;
        st.wireframe = true;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st.wireframe = false;
        engine.renderSvg(s, st);
    }

    function test_invalidStyle_maxPieces() public {
        EngineScene memory s = _scene(_triangle(0));
        EngineStyle memory st = _style();
        st.maxPieces = 16;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st.pieceSize = 64;
        st.maxPieces = 0;
        vm.expectRevert(TalismanEngineV1.InvalidStyle.selector);
        engine.renderSvg(s, st);

        st.maxPieces = 15;
        engine.renderSvg(s, st);
        // Whole faces are never cut, so no cap is needed.
        st.pieceSize = 0;
        st.maxPieces = 0;
        engine.renderSvg(s, st);
        st.wireframe = true;
        engine.renderSvg(s, st);
    }

    function test_renderHtmlValidates() public {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.faces[0][0] = 9;
        ViewerOptions memory v = engine.defaultViewer();
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.FaceIndexOutOfRange.selector, 0));
        engine.renderHtml(s, _style(), v);
    }

    function test_shadeCornersValidates() public {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.colors = new uint32[](0);
        vm.expectRevert(abi.encodeWithSelector(TalismanEngineV1.ColorCountMismatch.selector, 1, 0));
        engine.shadeCorners(s);
    }
}

contract TalismanEngineGeometryTest is EngineFixture {
    function test_orthographicProjectionIsExact() public view {
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), _style());
        assertTrue(
            LibString.contains(svg, '<polygon points="128,384 384,384 256,128" fill="#336699" stroke="#336699"/>')
        );
    }

    function test_projectionScalesWithSize() public view {
        EngineStyle memory st = _style();
        st.size = 100;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertTrue(
            LibString.startsWith(
                svg, '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100">'
            )
        );
        assertTrue(LibString.contains(svg, 'points="25,75 75,75 50,25"'));
    }

    function test_perspectiveProjection_centreAndFocal() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.camera.projection = Projection.Perspective;
        s.camera.fov = 90e18;
        s.camera.near = 1e16;
        // Depth 4, focal ~1: x = 256 +- 256 / 4.
        string memory svg = engine.renderSvg(s, _style());
        assertTrue(LibString.contains(svg, 'points="192,320 320,320 256,192"'));
    }

    function test_perspectiveProjection_lookingAlongAnotherAxis() public view {
        // The camera on +x looking back at the origin sees the triangle edge-on
        // turned to face it: rotate the mesh into the x = 0 plane facing +x.
        EngineMesh memory mesh = _triangle(0x336699);
        mesh.vertices[0] = [int256(0), -1e18, 1e18];
        mesh.vertices[1] = [int256(0), -1e18, -1e18];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        EngineScene memory s = _scene(mesh);
        s.camera.eye = [int256(4e18), 0, 0];
        string memory svg = engine.renderSvg(s, _style());
        assertTrue(LibString.contains(svg, 'points="128,384 384,384 256,128"'));
    }

    function test_cull_backKeepsFrontFaces() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        EngineStyle memory st = _style();
        assertEq(_count(engine.renderSvg(s, st), 'fill="#336699"'), 1);
        st.cull = CullFace.Front;
        assertEq(_count(engine.renderSvg(s, st), "<polygon"), 0);
        st.cull = CullFace.None;
        assertEq(_count(engine.renderSvg(s, st), 'fill="#336699"'), 1);
    }

    function test_cull_reversedWindingIsABackFace() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.faces[0] = [uint256(0), 2, 1];
        EngineStyle memory st = _style();
        assertEq(_count(engine.renderSvg(s, st), "<polygon"), 0);
        st.cull = CullFace.Front;
        assertEq(_count(engine.renderSvg(s, st), 'fill="#336699"'), 1);
    }

    function test_cull_perspectiveUsesTheEyeRay() public view {
        // Off to the side under perspective, the face is still seen from its
        // front: the test is against the ray from the eye, not the view axis.
        EngineMesh memory mesh = _triangle(0x336699);
        for (uint256 i; i < 3; ++i) {
            mesh.vertices[i][0] += 2e18;
        }
        EngineScene memory s = _scene(mesh);
        s.camera.projection = Projection.Perspective;
        s.camera.near = 1e16;
        assertEq(_count(engine.renderSvg(s, _style()), 'fill="#336699"'), 1);
    }

    function test_degenerateFaceIsNeverDrawn() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.vertices[2] = [int256(0), -1e18, 0];
        EngineStyle memory st = _style();
        st.cull = CullFace.None;
        assertEq(_count(engine.renderSvg(s, st), "<polygon"), 0);
    }

    function test_nearClipDropsFacesBehindOrStraddling() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.camera.near = 5e18;
        assertEq(_count(engine.renderSvg(s, _style()), "<polygon"), 0);

        s = _scene(_triangle(0x336699));
        s.mesh.vertices[2][2] = 5e18;
        s.camera.near = 1e16;
        s.camera.projection = Projection.Perspective;
        assertEq(_count(engine.renderSvg(s, _style()), "<polygon"), 0);
    }

    function test_drawOrder_farthestFirst() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](6);
        // Face 0 near (z = 1), face 1 far (z = -1): the far one is drawn first.
        mesh.vertices[0] = [int256(-1e18), -1e18, 1e18];
        mesh.vertices[1] = [int256(1e18), -1e18, 1e18];
        mesh.vertices[2] = [int256(0), 1e18, 1e18];
        mesh.vertices[3] = [int256(-1e18), -1e18, -1e18];
        mesh.vertices[4] = [int256(1e18), -1e18, -1e18];
        mesh.vertices[5] = [int256(0), 1e18, -1e18];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(3), 4, 5];
        mesh.colors = new uint32[](2);
        mesh.colors[0] = 0x111111;
        mesh.colors[1] = 0x222222;
        string memory svg = engine.renderSvg(_scene(mesh), _style());
        assertLt(LibString.indexOf(svg, 'fill="#222222"'), LibString.indexOf(svg, 'fill="#111111"'));
    }

    function test_drawOrder_tiesKeepFaceOrder() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](3);
        mesh.vertices[0] = [int256(-1e18), -1e18, 0];
        mesh.vertices[1] = [int256(1e18), -1e18, 0];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(1), 2, 0];
        mesh.colors = new uint32[](2);
        mesh.colors[0] = 0x111111;
        mesh.colors[1] = 0x222222;
        string memory svg = engine.renderSvg(_scene(mesh), _style());
        assertLt(LibString.indexOf(svg, 'fill="#111111"'), LibString.indexOf(svg, 'fill="#222222"'));
    }

    function test_negativeCoordinatesFormat() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.vertices[0] = [int256(-3e18), -1e18, 0];
        string memory svg = engine.renderSvg(s, _style());
        assertTrue(LibString.contains(svg, 'points="-128,384 384,384 256,128"'));
    }

    function test_fractionalCoordinatesFormatInTenths() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.vertices[2] = [int256(1e16), 1e18, 0];
        string memory svg = engine.renderSvg(s, _style());
        assertTrue(LibString.contains(svg, " 257.2,128"));
    }
}

contract TalismanEngineShadingTest is EngineFixture {
    function test_emissionScalesTheSurface() public view {
        EngineScene memory s = _scene(_triangle(0x80C040));
        s.shading.emission = 5e17;
        assertEq(_corner(s, 0, 0), 0x406020);
    }

    function test_surfaceIsNeverLitPastItself() public view {
        EngineScene memory s = _scene(_triangle(0x80C040));
        s.shading.emission = 3e18;
        assertEq(_corner(s, 0, 0), 0x80C040);
    }

    function test_diffuseHeadOn() public view {
        EngineScene memory s = _scene(_triangle(0x808080));
        s.shading.emission = 25e16;
        s.shading.diffuse = 5e17;
        // 128 * 0.75 = 96
        assertEq(_corner(s, 0, 0), 0x606060);
    }

    function test_diffuseFollowsTheAngle() public view {
        EngineScene memory s = _scene(_triangle(0xC8C8C8));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        // Light at 60 degrees off the normal: cos = 0.5, 200 * 0.5 = 100.
        s.light.vector = [int256(-866025403784438647), 0, -5e17];
        assertEq(_corner(s, 0, 0), 0x646464);
    }

    function test_sidedness_lightBehindTheFace() public view {
        EngineScene memory s = _scene(_triangle(0xC8C8C8));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.light.vector = [int256(0), 0, 1e18];

        s.shading.sidedness = Sidedness.OneSided;
        assertEq(_corner(s, 0, 0), 0);
        s.shading.sidedness = Sidedness.TwoSided;
        assertEq(_corner(s, 0, 0), 0);
        s.shading.sidedness = Sidedness.Absolute;
        assertEq(_corner(s, 0, 0), 0xC8C8C8);
    }

    function test_sidedness_faceSeenFromBehind() public view {
        EngineScene memory s = _scene(_triangle(0xC8C8C8));
        s.mesh.faces[0] = [uint256(0), 2, 1];
        s.shading.emission = 0;
        s.shading.diffuse = WAD;

        s.shading.sidedness = Sidedness.OneSided;
        assertEq(_corner(s, 0, 0), 0);
        s.shading.sidedness = Sidedness.TwoSided;
        assertEq(_corner(s, 0, 0), 0xC8C8C8);
        s.shading.sidedness = Sidedness.Absolute;
        assertEq(_corner(s, 0, 0), 0xC8C8C8);
    }

    function test_wrapLiftsTheTerminator() public view {
        EngineScene memory s = _scene(_triangle(0x969696));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.light.vector = [int256(-1e18), 0, 0];
        assertEq(_corner(s, 0, 0), 0);
        s.shading.wrap = 5e17;
        // (0 + 0.5) / 1.5 = 1/3 of 150
        assertEq(_corner(s, 0, 0), 0x323232);
    }

    function test_additiveLight() public view {
        EngineScene memory s = _scene(_triangle(0x102030));
        s.shading.lightColor = 0xFF0000;
        s.shading.ambientLight = 5e17;
        assertEq(_corner(s, 0, 0), 0x902030);

        s.shading.ambientLight = 0;
        s.shading.diffuseLight = 25e16;
        assertEq(_corner(s, 0, 0), 0x502030);
    }

    function test_channelsSaturate() public view {
        EngineScene memory s = _scene(_triangle(0xF0F0F0));
        s.shading.ambientLight = 2e18;
        assertEq(_corner(s, 0, 0), 0xFFFFFF);
    }

    function test_pointLightFalloff() public view {
        EngineScene memory s = _scene(_triangle(0x646464));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.light = EngineLight({
            kind: LightKind.Point, vector: [int256(-1e18), -1e18, 4e18], falloffDistance: 2e18, falloffMax: 10e18
        });
        // Vertex 0 sits right under the light, 4 away: falloff 0.5.
        assertEq(_corner(s, 0, 0), 0x323232);
        s.light.falloffMax = 25e16;
        assertEq(_corner(s, 0, 0), 0x191919);
    }

    function test_pointLightWithoutFalloff() public view {
        EngineScene memory s = _scene(_triangle(0x646464));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.light = EngineLight({
            kind: LightKind.Point, vector: [int256(-1e18), -1e18, 4e18], falloffDistance: 0, falloffMax: WAD
        });
        assertEq(_corner(s, 0, 0), 0x646464);
    }

    function test_pointLightOnTheVertex() public view {
        EngineScene memory s = _scene(_triangle(0x646464));
        s.light = EngineLight({
            kind: LightKind.Point, vector: [int256(-1e18), -1e18, 0], falloffDistance: WAD, falloffMax: 2e18
        });
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.shading.wrap = 0;
        // No direction to the light: only the wrap term could light it.
        assertEq(_corner(s, 0, 0), 0);
    }

    function test_specular_additive() public view {
        EngineScene memory s = _scene(_triangle(0x000000));
        s.shading.emission = 0;
        s.shading.specular = 5e17;
        s.shading.shininess = 8;
        s.shading.highlightOver = false;
        // Ortho view and head-on light: N.H = 1.
        assertEq(_corner(s, 0, 0), 0x808080);
    }

    function test_specular_overBlends() public view {
        EngineScene memory s = _scene(_triangle(0x000000));
        s.shading.emission = 0;
        s.shading.specular = 3e18;
        s.shading.highlightOver = true;
        assertEq(_corner(s, 0, 0), 0xFFFFFF);
        s.shading.specular = 25e16;
        assertEq(_corner(s, 0, 0), 0x404040);
    }

    function test_specular_tintPullsTowardSurface() public view {
        EngineScene memory s = _scene(_triangle(0xFF0000));
        s.shading.emission = 0;
        s.shading.specular = WAD;
        s.shading.highlightTint = WAD;
        assertEq(_corner(s, 0, 0), 0xFF0000);
        s.shading.highlightTint = 5e17;
        assertEq(_corner(s, 0, 0), 0xFF8080);
    }

    function test_specular_shininessNarrows() public view {
        EngineScene memory s = _scene(_triangle(0x000000));
        s.shading.emission = 0;
        s.shading.specular = WAD;
        s.shading.highlightOver = false;
        // Light 60 degrees off: N.H = cos 30 = 0.866.
        s.light.vector = [int256(-866025403784438647), 0, -5e17];
        s.shading.shininess = 1;
        uint32 wide = _corner(s, 0, 0);
        s.shading.shininess = 16;
        uint32 narrow = _corner(s, 0, 0);
        assertEq(wide & 0xFF, 221);
        // 0.866^16 = 0.1001 of 255.
        assertEq(narrow & 0xFF, 26);
    }

    function test_rim() public view {
        EngineScene memory s = _scene(_triangle(0x000000));
        s.shading.emission = 0;
        s.shading.rim = WAD;
        s.shading.rimPower = 1;
        s.shading.highlightOver = false;
        // Seen head-on there is no rim.
        assertEq(_corner(s, 0, 0), 0);
        s.camera.eye = [int256(4e18), 0, 4e18];
        // 45 degrees: 1 - 0.707 = 0.293 of 255.
        assertEq(_corner(s, 0, 0) & 0xFF, 75);
    }

    function test_rimSeenFromBehindIsFull() public view {
        EngineScene memory s = _scene(_triangle(0x000000));
        s.mesh.faces[0] = [uint256(0), 2, 1];
        s.shading.sidedness = Sidedness.OneSided;
        s.shading.emission = 0;
        s.shading.rim = WAD;
        s.shading.rimPower = 2;
        s.shading.highlightOver = false;
        // The normal faces away: N.V clamps to 0 and the rim is at full strength.
        assertEq(_corner(s, 0, 0), 0xFFFFFF);
    }

    function test_perVertexColours() public view {
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.colorMode = ColorMode.PerVertex;
        s.mesh.colors = new uint32[](3);
        s.mesh.colors[0] = 0xFF0000;
        s.mesh.colors[1] = 0x00FF00;
        s.mesh.colors[2] = 0x0000FF;
        uint32[3][] memory c = engine.shadeCorners(s);
        assertEq(c[0][0], 0xFF0000);
        assertEq(c[0][1], 0x00FF00);
        assertEq(c[0][2], 0x0000FF);
    }

    function test_customNormals_perFace() public view {
        EngineScene memory s = _scene(_triangle(0xC8C8C8));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.shading.sidedness = Sidedness.OneSided;
        s.mesh.normalMode = NormalMode.PerFace;
        s.mesh.normals = new int256[3][](1);
        // Turned 60 degrees off the light, and unnormalised: cos = 0.5.
        s.mesh.normals[0] = [int256(-866025403784438647) * 3, 0, 5e17 * 3];
        assertEq(_corner(s, 0, 0), 0x646464);
    }

    function test_customNormals_perVertexShadeEachCorner() public view {
        EngineScene memory s = _scene(_triangle(0xC8C8C8));
        s.shading.emission = 0;
        s.shading.diffuse = WAD;
        s.shading.sidedness = Sidedness.OneSided;
        s.mesh.normalMode = NormalMode.PerVertex;
        s.mesh.normals = new int256[3][](3);
        s.mesh.normals[0] = [int256(0), 0, 1e18];
        s.mesh.normals[1] = [int256(-866025403784438647), 0, 5e17];
        s.mesh.normals[2] = [int256(0), 0, -1e18];
        uint32[3][] memory c = engine.shadeCorners(s);
        assertEq(c[0][0], 0xC8C8C8);
        assertEq(c[0][1], 0x646464);
        assertEq(c[0][2], 0);
    }

    function test_customNormalsDoNotChangeCulling() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.normalMode = NormalMode.PerFace;
        s.mesh.normals = new int256[3][](1);
        s.mesh.normals[0] = [int256(0), 0, -1e18];
        assertEq(_count(engine.renderSvg(s, _style()), 'fill="#336699"'), 1);
    }

    function test_shadeCornersIncludesCulledFaces() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.faces[0] = [uint256(0), 2, 1];
        assertEq(engine.shadeCorners(s)[0][0], 0x336699);
    }
}

contract TalismanEngineSvgTest is EngineFixture {
    function _rgbScene() internal pure returns (EngineScene memory s) {
        s = _scene(_triangle(0));
        s.mesh.colorMode = ColorMode.PerVertex;
        s.mesh.colors = new uint32[](3);
        s.mesh.colors[0] = 0xFF0000;
        s.mesh.colors[1] = 0x00FF00;
        s.mesh.colors[2] = 0x0000FF;
    }

    /// @dev Corners on one line in colour space: a single light ramp.
    function _rampScene() internal pure returns (EngineScene memory s) {
        s = _scene(_triangle(0));
        s.mesh.colorMode = ColorMode.PerVertex;
        s.mesh.colors = new uint32[](3);
        s.mesh.colors[0] = 0x200000;
        s.mesh.colors[1] = 0xE00000;
        s.mesh.colors[2] = 0x800000;
    }

    function test_document_backgroundSolid() public view {
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), _style());
        assertTrue(
            LibString.startsWith(
                svg,
                '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">\n<rect width="512" height="512" fill="#000000"/>\n'
            )
        );
        assertTrue(LibString.endsWith(svg, "</svg>"));
        assertFalse(LibString.contains(svg, "<defs>"));
    }

    function test_document_backgroundGradient() public view {
        EngineStyle memory st = _style();
        st.background = Background({kind: BackgroundKind.VerticalGradient, top: 0xFFE296, bottom: 0xEEFF96});
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertTrue(
            LibString.contains(
                svg,
                '<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe296"/><stop offset="1" stop-color="#eeff96"/></linearGradient>'
            )
        );
        assertTrue(LibString.contains(svg, '<rect width="512" height="512" fill="url(#bg)"/>'));
    }

    function test_document_backgroundTransparent() public view {
        EngineStyle memory st = _style();
        st.background.kind = BackgroundKind.Transparent;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertFalse(LibString.contains(svg, "<rect"));
    }

    function test_document_invertWrapsEverything() public view {
        EngineStyle memory st = _style();
        st.invert = true;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertTrue(LibString.contains(svg, '<filter id="inv" color-interpolation-filters="sRGB">'));
        uint256 open = LibString.indexOf(svg, '<g filter="url(#inv)">');
        assertLt(open, LibString.indexOf(svg, "<rect"));
        assertTrue(LibString.endsWith(svg, "</g>\n</svg>"));
    }

    function test_flatFace_onePaintNoGradient() public view {
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), _style());
        assertEq(_count(svg, "<linearGradient"), 0);
        assertEq(_count(svg, 'fill="#336699"'), 1);
        assertEq(_count(svg, 'stroke="#336699"'), 1);
    }

    function test_seamsOff_noStrokePass() public view {
        EngineStyle memory st = _style();
        st.seams = false;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertFalse(LibString.contains(svg, "stroke"));
    }

    /// @dev With an overlay the order is base fill, overlay fill, base
    ///      stroke, overlay stroke: the opaque base stroke resets the band
    ///      either side of the edge, and the overlay lands on it exactly once.
    function test_seams_overlayFaceOrder() public view {
        string memory svg = engine.renderSvg(_rgbScene(), _style());
        assertTrue(LibString.contains(svg, '<g stroke-linejoin="round" stroke-width="1">\n<g class="a">\n<polygon'));
        uint256 baseFill = LibString.indexOf(svg, 'fill="url(#g0)"/>');
        uint256 overlayFill = LibString.indexOf(svg, 'fill="url(#g1)"/>');
        uint256 baseStroke = LibString.indexOf(svg, 'fill="none" stroke="url(#g0)"/>');
        uint256 overlayStroke = LibString.indexOf(svg, 'fill="none" stroke="url(#g1)"/>');
        assertLt(baseFill, overlayFill);
        assertLt(overlayFill, baseStroke);
        assertLt(baseStroke, overlayStroke);
        assertLt(overlayStroke, bytes(svg).length);
        assertTrue(LibString.endsWith(svg, "</g>\n</svg>"));
    }

    function test_seams_flatFaceStrokesItself() public view {
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), _style());
        assertEq(_count(svg, "<polygon"), 1);
        assertTrue(LibString.contains(svg, 'fill="#336699" stroke="#336699"/>'));
    }

    function test_colinearCorners_oneExactGradient() public view {
        string memory svg = engine.renderSvg(_rampScene(), _style());
        assertEq(_count(svg, "<linearGradient"), 1);
        assertEq(_count(svg, 'fill="url(#g0)"'), 1);
        assertTrue(LibString.contains(svg, 'stop-color="#200000"'));
        assertTrue(LibString.contains(svg, 'stop-color="#e00000"'));
    }

    function test_colinearCorners_gradientRunsBetweenTheExtremes() public view {
        string memory svg = engine.renderSvg(_rampScene(), _style());
        // The field is darkest at corner 0 (128, 384) and brightest at corner 1
        // (384, 384): the ramp starts on corner 0 and runs along x. Its vector
        // reaches twice the canvas, 1024 px, so corner 1 is a quarter along.
        assertTrue(
            LibString.contains(
                svg,
                'x1="128" y1="384" x2="1152" y2="384"><stop offset="0" stop-color="#200000"/><stop offset="0.25" stop-color="#e00000"/>'
            )
        );
    }

    function test_threeColourCorners_baseAndOverlay() public view {
        EngineStyle memory st = _style();
        st.seams = false;
        string memory svg = engine.renderSvg(_rgbScene(), st);
        // Base and overlay, then the three exact corner layers.
        assertEq(_count(svg, "<linearGradient"), 5);
        // The overlay fades the third corner's colour to nothing.
        assertTrue(LibString.contains(svg, 'stop-color="#0000ff" stop-opacity="0"'));
        assertEq(_count(svg, 'fill="url(#g0)"'), 1);
        assertEq(_count(svg, 'fill="url(#g1)"'), 1);
        assertEq(_count(svg, "stroke"), 0);
    }

    /// @dev Each corner layer runs from its corner's colour to black on the
    ///      opposite edge; summed they are the blend. The second and third are
    ///      added, all three overhang a clip of the face grown half a pixel,
    ///      and the approximate layers sit beside them for renderers that
    ///      cannot add.
    function test_exactBlend_cornerLayersAdded() public view {
        string memory svg = engine.renderSvg(_rgbScene(), _style());
        assertTrue(
            LibString.contains(
                svg,
                "<style>.e{display:none}@supports (mix-blend-mode:plus-lighter){.e{display:inline}.a{display:none}}</style>"
            )
        );
        // Red at (128, 384) fades toward the opposite edge, 257 px away.
        assertTrue(LibString.contains(svg, '<linearGradient id="g2" gradientUnits="userSpaceOnUse" x1="128" y1="384"'));
        assertTrue(LibString.contains(svg, '<stop offset="0" stop-color="#ff0000"/><stop offset="0.2'));
        assertEq(_count(svg, 'stop-color="#000000"/></linearGradient>'), 3);
        assertTrue(LibString.contains(svg, '<g class="e" clip-path="url(#k0)">'));
        assertTrue(LibString.contains(svg, '<clipPath id="k0"><polygon points="'));
        assertEq(_count(svg, 'style="mix-blend-mode:plus-lighter"'), 2);
        assertLt(LibString.indexOf(svg, 'fill="url(#g2)"/>'), LibString.indexOf(svg, 'fill="url(#g3)" style='));
        assertLt(LibString.indexOf(svg, '<g class="a">'), LibString.indexOf(svg, '<g class="e"'));
    }

    function test_exactBlend_onlyWhereTheLayersFallShort() public view {
        // Flat, and colours on one line: the plain layers are exact already.
        assertFalse(LibString.contains(engine.renderSvg(_scene(_triangle(0x336699)), _style()), "<style>"));
        string memory ramp = engine.renderSvg(_rampScene(), _style());
        assertFalse(LibString.contains(ramp, "<style>"));
        assertFalse(LibString.contains(ramp, "plus-lighter"));
        EngineStyle memory st = _style();
        st.gouraud = false;
        assertFalse(LibString.contains(engine.renderSvg(_rgbScene(), st), "plus-lighter"));
    }

    function test_threeColourCorners_overlayRunsFromCornerToOppositeEdge() public view {
        string memory svg = engine.renderSvg(_rgbScene(), _style());
        // The widest pair is 0-1 (red-green, a tie resolved to the first),
        // leaving blue at (256, 128), 256 px above the bottom edge it fades to.
        assertTrue(
            LibString.contains(
                svg,
                '<linearGradient id="g1" gradientUnits="userSpaceOnUse" x1="256" y1="128" x2="256" y2="1152"><stop offset="0" stop-color="#0000ff"/><stop offset="0.25" stop-color="#0000ff" stop-opacity="0"/>'
            )
        );
    }

    function test_gouraudOff_fillsTheMean() public view {
        EngineStyle memory st = _style();
        st.gouraud = false;
        string memory svg = engine.renderSvg(_rgbScene(), st);
        assertEq(_count(svg, "<linearGradient"), 0);
        assertTrue(LibString.contains(svg, 'fill="#555555"'));
    }

    function test_faceGradientReachCoversAFaceLargerThanTheCanvas() public view {
        EngineScene memory s = _rampScene();
        s.mesh.vertices[0] = [int256(-5e18), -1e18, 0];
        s.mesh.vertices[1] = [int256(5e18), -1e18, 0];
        string memory svg = engine.renderSvg(s, _style());
        // 1280 px between the ramp's ends, beyond the 1024 px default reach.
        assertTrue(LibString.contains(svg, 'x1="-384" y1="384" x2="896.1" y2="384"'));
        assertTrue(LibString.contains(svg, '<stop offset="0.999921" stop-color="#e00000"/>'));
    }

    function test_gradientIdsAreSequentialAndUsed() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](3);
        mesh.vertices[0] = [int256(-1e18), -1e18, 0];
        mesh.vertices[1] = [int256(1e18), -1e18, 0];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.faces = new uint256[3][](3);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(1), 2, 0];
        mesh.faces[2] = [uint256(2), 0, 1];
        mesh.colorMode = ColorMode.PerVertex;
        mesh.colors = new uint32[](3);
        mesh.colors[0] = 0xFF0000;
        mesh.colors[1] = 0x00FF00;
        mesh.colors[2] = 0x0000FF;
        string memory svg = engine.renderSvg(_scene(mesh), _style());
        // Per face: base and overlay, then one gradient per corner.
        uint256 n = _count(svg, "<linearGradient");
        assertEq(n, 15);
        for (uint256 i; i < n; ++i) {
            string memory id = string.concat("g", LibString.toString(i));
            assertEq(_count(svg, string.concat('id="', id, '"')), 1);
            assertGt(_count(svg, string.concat("url(#", id, ")")), 0);
        }
    }

    function test_wireframe_edgesInTheirEndColours() public view {
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        st.strokeWidth = 40;
        string memory svg = engine.renderSvg(_rgbScene(), st);
        // Three edges of 256 to 286 px, each cut into five pieces of at most
        // 64 px, sharing one gradient laid along the whole edge.
        assertEq(_count(svg, "<line "), 15);
        assertEq(_count(svg, "<polygon"), 0);
        assertEq(_count(svg, "<linearGradient"), 3);
        assertTrue(
            LibString.contains(svg, 'x1="128" y1="384" x2="384" y2="384"><stop offset="0" stop-color="#ff0000"/>')
        );
        assertEq(_count(svg, 'stroke="url(#g0)"'), 5);
        assertTrue(LibString.contains(svg, '<g fill="none" stroke-linecap="round" stroke-width="4">'));
        assertTrue(LibString.contains(svg, '<line x1="128" y1="384" x2="179.2" y2="384" stroke="url(#g0)"/>'));
    }

    function test_wireframe_edgesCappedByMaxPieces() public view {
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        st.maxPieces = 2;
        assertEq(_count(engine.renderSvg(_rgbScene(), st), "<line "), 6);
        st.pieceSize = 1;
        st.maxPieces = 15;
        assertEq(_count(engine.renderSvg(_rgbScene(), st), "<line "), 45);
    }

    function test_wireframe_flatAndSameColourEdges() public view {
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertEq(_count(svg, 'stroke="#336699"'), 15);
        st.gouraud = false;
        svg = engine.renderSvg(_rgbScene(), st);
        assertEq(_count(svg, 'stroke="#555555"'), 15);
    }

    /// @dev The fixture triangle, plus a grey one tilted through it in depth
    ///      and overlapping it on screen: the two conflict, so both are cut.
    function _crossed(EngineMesh memory mesh) internal pure returns (EngineMesh memory out) {
        uint256 nv = mesh.vertices.length;
        uint256 nf = mesh.faces.length;
        out.vertices = new int256[3][](nv + 3);
        out.faces = new uint256[3][](nf + 1);
        for (uint256 i; i < nv; ++i) {
            out.vertices[i] = mesh.vertices[i];
        }
        for (uint256 i; i < nf; ++i) {
            out.faces[i] = mesh.faces[i];
        }
        out.vertices[nv] = [int256(-5e17), -5e17, -1e18];
        out.vertices[nv + 1] = [int256(15e17), -5e17, 1e18];
        out.vertices[nv + 2] = [int256(5e17), 15e17, 0];
        out.faces[nf] = [nv, nv + 1, nv + 2];
        out.colorMode = mesh.colorMode;
        out.colors = new uint32[](mesh.colorMode == ColorMode.PerFace ? nf + 1 : nv + 3);
        for (uint256 i; i < mesh.colors.length; ++i) {
            out.colors[i] = mesh.colors[i];
        }
        out.colors[out.colors.length - 1] = 0x999999;
        if (mesh.colorMode == ColorMode.PerVertex) {
            out.colors[nv] = 0x999999;
            out.colors[nv + 1] = 0x999999;
        }
    }

    function test_facePieces_cutOverlappingFacesIntoAGrid() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        EngineScene memory s = _scene(_crossed(_triangle(0x336699)));
        // The blue face's longest edge is 286 px: five rows, 25 pieces. It is
        // defined once, drawn whole, then drawn clipped to each piece.
        string memory svg = engine.renderSvg(s, st);
        string memory blue = _defIdOf(svg, "#336699");
        assertEq(_count(svg, 'fill="#336699"'), 1);
        assertEq(_count(svg, string.concat(blue, "/>")), 1);
        assertEq(_count(svg, string.concat(blue, ' clip-path="url(#c')), 25);
        st.pieceSize = 100;
        svg = engine.renderSvg(s, st);
        assertEq(_count(svg, string.concat(_defIdOf(svg, "#336699"), ' clip-path="url(#c')), 9);
        st.pieceSize = 0;
        svg = engine.renderSvg(s, st);
        assertEq(_count(svg, "<use"), 0);
        assertEq(_count(svg, 'fill="#336699"'), 1);
    }

    function test_facePieces_cappedByMaxPieces() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        st.maxPieces = 3;
        EngineScene memory s = _scene(_crossed(_triangle(0x336699)));
        // Five rows by size, held to three: nine pieces.
        string memory svg = engine.renderSvg(s, st);
        assertEq(_count(svg, string.concat(_defIdOf(svg, "#336699"), ' clip-path="url(#c')), 9);
        st.maxPieces = 1;
        svg = engine.renderSvg(s, st);
        assertEq(_count(svg, "<use"), 0);
    }

    /// @dev Fifteen rows are 225 pieces, the most a sort key can number.
    function test_facePieces_mostPieces() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 16;
        st.maxPieces = 15;
        string memory svg = engine.renderSvg(_scene(_crossed(_triangle(0x336699))), st);
        assertEq(_count(svg, string.concat(_defIdOf(svg, "#336699"), ' clip-path="url(#c')), 225);
        assertTrue(LibString.endsWith(svg, "</svg>"));
    }

    function test_facePieces_loneFacesStayWhole() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        string memory svg = engine.renderSvg(_scene(_triangle(0x336699)), st);
        assertEq(_count(svg, "<use"), 0);
        assertEq(_count(svg, "<polygon"), 1);
    }

    /// @dev Coplanar faces at one depth, or faces sharing a vertex, cannot be
    ///      misordered whole, so neither is cut.
    function test_facePieces_neighboursAndFlatOverlapsStayWhole() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        st.cull = CullFace.None;
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](4);
        mesh.vertices[0] = [int256(-1e18), -1e18, 0];
        mesh.vertices[1] = [int256(1e18), -1e18, 0];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.vertices[3] = [int256(0), -1e18, 1e18];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(0), 3, 2];
        mesh.colors = new uint32[](2);
        mesh.colors[0] = 0x111111;
        mesh.colors[1] = 0x222222;
        assertEq(_count(engine.renderSvg(_scene(mesh), st), "<use"), 0);
    }

    /// @dev Two tilted faces whose bounding boxes overlap but whose triangles
    ///      do not: the lower-left half of a square and a triangle past its
    ///      diagonal.
    function test_facePieces_boxesOverlapTrianglesDoNot() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](6);
        mesh.vertices[0] = [int256(-1e18), -1e18, 5e17];
        mesh.vertices[1] = [int256(1e18), -1e18, -5e17];
        mesh.vertices[2] = [int256(-1e18), 1e18, 0];
        mesh.vertices[3] = [int256(1e18), 1e18, 5e17];
        mesh.vertices[4] = [int256(-6e17), 1e18, -5e17];
        mesh.vertices[5] = [int256(1e18), -6e17, 0];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(3), 4, 5];
        mesh.colors = new uint32[](2);
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        st.cull = CullFace.None;
        assertEq(_count(engine.renderSvg(_scene(mesh), st), "<use"), 0);
    }

    /// @dev A face folded back over its neighbour: they overlap on screen and
    ///      in depth, but share an edge, so neither is cut.
    function test_facePieces_foldedNeighboursStayWhole() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](4);
        mesh.vertices[0] = [int256(-1e18), -1e18, 5e17];
        mesh.vertices[1] = [int256(1e18), -1e18, -5e17];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.vertices[3] = [int256(0), 5e17, 1e18];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(0), 1, 3];
        mesh.colors = new uint32[](2);
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        st.cull = CullFace.None;
        assertEq(_count(engine.renderSvg(_scene(mesh), st), "<use"), 0);
    }

    /// @dev A blue face a pixel thick across the grey one: its pieces are
    ///      thinner than their growth, which is capped, and one edge-on face
    ///      rounds to no area on screen and is not grown at all.
    function test_facePieces_hairlineFaces() public view {
        EngineMesh memory mesh = _crossed(_triangle(0x336699));
        mesh.vertices[0] = [int256(-1e18), 0, 0];
        mesh.vertices[1] = [int256(1e18), 0, 0];
        mesh.vertices[2] = [int256(0), 78e14, 0];
        EngineStyle memory st = _style();
        st.pieceSize = 16;
        string memory svg = engine.renderSvg(_scene(mesh), st);
        assertGt(_count(svg, "<clipPath"), 0);
        mesh.vertices[2] = [int256(0), 1e14, 0];
        svg = engine.renderSvg(_scene(mesh), st);
        assertTrue(LibString.endsWith(svg, "</svg>"));
    }

    function test_facePieces_separatedFacesStayWhole() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        EngineMesh memory mesh = _crossed(_triangle(0x336699));
        // Slide the grey face clear of the blue one on screen, keeping its depth.
        for (uint256 k = 3; k < 6; ++k) {
            mesh.vertices[k][0] += 3e18;
        }
        assertEq(_count(engine.renderSvg(_scene(mesh), st), "<use"), 0);
    }

    /// @dev Two rows: three pieces pointing like the face and one the other
    ///      way, meeting at the edge midpoints, each clip pushed half a pixel
    ///      past its edges so neighbours overlap.
    function test_facePieces_tileTheFace() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 200;
        string memory svg = engine.renderSvg(_scene(_crossed(_triangle(0x336699))), st);
        string memory blue = _defIdOf(svg, "#336699");
        assertEq(_count(svg, string.concat(blue, " clip-path")), 4);
        assertLt(
            LibString.indexOf(svg, string.concat(blue, "/>")), LibString.indexOf(svg, string.concat(blue, " clip-path"))
        );
        // Unclipped, the first piece would be 128,384 256,384 192,256; grown,
        // its bottom edge drops half a pixel and its slanted sides move out
        // with it.
        assertFalse(LibString.contains(svg, 'points="128,384 256,384 192,256"'));
        assertTrue(LibString.contains(svg, '"><polygon points="127.2,384.5 256.8,384.5 192,254.9"/></clipPath>'));
    }

    function test_facePieces_clipGrowthIsCappedOnSlivers() public view {
        // A blue sliver 2.6 px thick, lying across the grey face.
        EngineMesh memory mesh = _crossed(_triangle(0x336699));
        mesh.vertices[0] = [int256(-1e18), 0, 0];
        mesh.vertices[1] = [int256(1e18), 0, 0];
        mesh.vertices[2] = [int256(0), 2e16, 0];
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        string memory svg = engine.renderSvg(_scene(mesh), st);
        assertGt(_count(svg, "<clipPath"), 0);
        assertTrue(LibString.endsWith(svg, "</svg>"));
    }

    function test_facePieces_shareTheirFacesGradients() public view {
        EngineStyle memory st = _style();
        st.pieceSize = 64;
        string memory svg = engine.renderSvg(_scene(_crossed(_rampScene().mesh)), st);
        // One gradient for the red ramp, none for the flat grey face.
        assertEq(_count(svg, "<linearGradient"), 1);
        assertEq(_count(svg, 'fill="url(#g0)"'), 1);
        assertEq(_count(svg, 'stroke="url(#g0)"'), 1);
        assertEq(_count(svg, string.concat(_defIdOf(svg, "url(#g0)"), " clip-path")), 25);
    }

    /// @dev Face A slopes from near (z = 1) on the left to far (z = -1) on
    ///      the right, through face B at z = 0. Whole faces draw one over the
    ///      other everywhere; in pieces, A is under B on the right and over it
    ///      on the left.
    /// @dev `<use href="#fN"` for the face defined in the colour `color`.
    function _defIdOf(string memory svg, string memory color) internal pure returns (string memory) {
        uint256 at = LibString.lastIndexOf(LibString.slice(svg, 0, LibString.indexOf(svg, color)), '<g id="');
        uint256 end = LibString.indexOf(svg, '"', at + 7);
        return string.concat('<use href="#', LibString.slice(svg, at + 7, end), '"');
    }

    function test_facePieces_orderCrossingFaces() public view {
        EngineMesh memory mesh;
        mesh.vertices = new int256[3][](6);
        mesh.vertices[0] = [int256(-1e18), -1e18, 1e18];
        mesh.vertices[1] = [int256(1e18), -1e18, -1e18];
        mesh.vertices[2] = [int256(0), 1e18, 0];
        mesh.vertices[3] = [int256(-1e18), -8e17, 0];
        mesh.vertices[4] = [int256(1e18), -8e17, 0];
        mesh.vertices[5] = [int256(0), 9e17, 0];
        mesh.faces = new uint256[3][](2);
        mesh.faces[0] = [uint256(0), 1, 2];
        mesh.faces[1] = [uint256(3), 4, 5];
        mesh.colors = new uint32[](2);
        mesh.colors[0] = 0xAA0000;
        mesh.colors[1] = 0x0000BB;
        EngineStyle memory st = _style();
        st.seams = false;

        string memory whole = engine.renderSvg(_scene(mesh), st);
        assertLt(LibString.lastIndexOf(whole, "#aa0000"), LibString.indexOf(whole, "#0000bb"));

        st.pieceSize = 64;
        string memory cut = engine.renderSvg(_scene(mesh), st);
        // Each face is defined once; its drawings refer to it by id.
        string memory a = _defIdOf(cut, "#aa0000");
        string memory b = _defIdOf(cut, "#0000bb");
        uint256 body = LibString.indexOf(cut, "</defs>");
        uint256 firstA = LibString.indexOf(cut, a, body);
        uint256 lastA = LibString.lastIndexOf(cut, a);
        uint256 firstB = LibString.indexOf(cut, b, body);
        uint256 lastB = LibString.lastIndexOf(cut, b);
        assertLt(firstA, firstB);
        assertLt(firstB, lastA);
        assertLt(lastB, lastA);
    }

    /// @dev The bottom edge runs from near (z = 1) on the left to far
    ///      (z = -1) on the right: its right-hand piece is drawn first, its
    ///      left-hand piece last, whatever the edge's own direction.
    function test_wireframe_piecesOrderByTheirOwnDepth() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.vertices[0][2] = 1e18;
        s.mesh.vertices[1][2] = -1e18;
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        string memory svg = engine.renderSvg(s, st);
        uint256 farPiece = LibString.indexOf(svg, '<line x1="332.8" y1="384" x2="384" y2="384"');
        uint256 nearPiece = LibString.indexOf(svg, '<line x1="128" y1="384" x2="179.2" y2="384"');
        assertLt(farPiece, nearPiece);
        assertLt(nearPiece, bytes(svg).length);
    }

    function test_wireframe_shortEdgesStayWhole() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        for (uint256 i; i < 3; ++i) {
            s.mesh.vertices[i][0] /= 8;
            s.mesh.vertices[i][1] /= 8;
        }
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        assertEq(_count(engine.renderSvg(s, st), "<line "), 3);
    }

    function test_wireframe_longEdgesCapAtEightPieces() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.camera.extent = 25e16;
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.pieceSize = 64;
        st.cull = CullFace.None;
        assertEq(_count(engine.renderSvg(s, st), "<line "), 24);
    }

    function test_outputIsAscii() public view {
        _assertAscii(engine.renderSvg(_rgbScene(), _style()));
    }
}

contract TalismanEngineHtmlTest is EngineFixture {
    function test_document_shapeAndScript() public view {
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), _style(), engine.defaultViewer());
        assertTrue(LibString.startsWith(html, '<!DOCTYPE html><html><head><meta charset="utf-8">'));
        assertTrue(LibString.contains(html, '<div id="engine"></div><script>var E={'));
        assertTrue(
            LibString.contains(
                html, string.concat("};</script><script>", TalismanEngineViewerScript.JS, "</script></body></html>")
            )
        );
        assertTrue(LibString.endsWith(html, "</script></body></html>"));
        assertFalse(LibString.contains(html, TalismanEngineInspectorScript.JS));
        _assertAscii(html);
    }

    /// @dev The ease runs from `t0`; resetting it on resume, less the hold,
    ///      eases the spin back up after a drag instead of jumping to speed.
    function test_viewerScript_easesBackUpAfterADrag() public pure {
        string memory js = TalismanEngineViewerScript.JS;
        assertTrue(
            LibString.contains(
                js, "if(!spin&&!held){spin=true;t0=performance.now()-vw.sd;requestAnimationFrame(tick);}},5000);"
            )
        );
        assertEq(LibString.split(js, "t0=").length - 1, 2);
    }

    function test_inspector_followsTheViewerScriptWhenAskedFor() public view {
        ViewerOptions memory v = engine.defaultViewer();
        v.inspector = true;
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), _style(), v);
        assertTrue(
            LibString.endsWith(
                html,
                string.concat(
                    "};</script><script>",
                    TalismanEngineViewerScript.JS,
                    "</script><script>",
                    TalismanEngineInspectorScript.JS,
                    "</script></body></html>"
                )
            )
        );
        _assertAscii(html);
    }

    function test_inspector_blobMatchesTheSourceConstant() public view {
        assertEq(string(SSTORE2.read(inspector)), TalismanEngineInspectorScript.JS);
    }

    /// @dev Recorders turn the mesh frame by frame through this hook rather
    ///      than sampling the viewer's own animation, which browsers throttle
    ///      in hidden frames.
    function test_document_exposesTheFrameHook() public view {
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), _style(), engine.defaultViewer());
        assertTrue(LibString.contains(html, "window.TalismanEngine={frame:function(a){held=true;"));
        assertTrue(LibString.contains(html, "render();return cv;},"));
    }

    function test_document_exposesTheToolHooks() public view {
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), _style(), engine.defaultViewer());
        assertTrue(LibString.contains(html, "state:state,set:function(o){"));
        assertTrue(LibString.contains(html, "onDraw:function(f){subs.push(f);}};"));
    }

    function test_meshData() public view {
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), _style(), engine.defaultViewer());
        assertTrue(
            LibString.contains(
                html, "v:[-1000000,-1000000,0,1000000,-1000000,0,0,1000000,0],f:[0,1,2],c:[3368601],cm:0,n:[],nm:0"
            )
        );
    }

    function test_normalsData() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.normalMode = NormalMode.PerFace;
        s.mesh.normals = new int256[3][](1);
        s.mesh.normals[0] = [int256(0), 0, 5e18];
        string memory html = engine.renderHtml(s, _style(), engine.defaultViewer());
        assertTrue(LibString.contains(html, "n:[0,0,1000000],nm:1"));
    }

    function test_normalsData_perVertex() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.mesh.normalMode = NormalMode.PerVertex;
        s.mesh.normals = new int256[3][](3);
        s.mesh.normals[0] = [int256(0), 0, 1e18];
        s.mesh.normals[1] = [int256(3e18), 0, 4e18];
        s.mesh.normals[2] = [int256(0), -2e18, 0];
        string memory html = engine.renderHtml(s, _style(), engine.defaultViewer());
        assertTrue(LibString.contains(html, "n:[0,0,1000000,600000,0,800000,0,-1000000,0],nm:2"));
    }

    function test_sceneData() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.shading.specular = 25e16;
        s.shading.shininess = 12;
        s.shading.highlightTint = 5e17;
        s.shading.highlightOver = true;
        string memory html = engine.renderHtml(s, _style(), engine.defaultViewer());
        assertTrue(
            LibString.contains(html, ",cam:{e:[0,0,4000000],t:[0,0,0],u:[0,1000000,0],p:1,fov:35,ex:2000000,n:0}")
        );
        assertTrue(LibString.contains(html, ",l:{k:0,v:[0,0,-1000000],fd:0,fm:1}"));
        assertTrue(
            LibString.contains(
                html, ",s:{sd:1,em:1,df:0,wr:0,lc:16777215,al:0,dl:0,sp:0.25,sh:12,rm:0,rp:0,hc:16777215,ht:0.5,ho:1}"
            )
        );
    }

    function test_styleAndViewerData() public view {
        EngineStyle memory st = _style();
        st.wireframe = true;
        st.strokeWidth = 45;
        ViewerOptions memory v = ViewerOptions({
            orbit: false,
            autoRotate: true,
            spinSpeed: 1250,
            spinStallMs: 100,
            spinEaseMs: 800,
            depthTest: false,
            preserveDrawingBuffer: true,
            inspector: false
        });
        string memory html = engine.renderHtml(_scene(_triangle(0x336699)), st, v);
        assertTrue(LibString.contains(html, ",st:{cull:1,g:1,sm:1,wf:1,sw:4.5,ps:0,mp:8,size:512,bg:[0,0]}"));
        assertTrue(LibString.contains(html, ",vw:{orbit:0,ar:1,spd:1.25,sd:100,se:800,dt:0,pdb:1}"));
    }

    function test_backgroundCss() public view {
        EngineStyle memory st = _style();
        EngineScene memory s = _scene(_triangle(0x336699));
        ViewerOptions memory v = engine.defaultViewer();
        assertTrue(LibString.contains(engine.renderHtml(s, st, v), "touch-action:none;background:#000000}"));
        st.background = Background({kind: BackgroundKind.VerticalGradient, top: 0xFFE296, bottom: 0xEEFF96});
        assertTrue(LibString.contains(engine.renderHtml(s, st, v), "background:linear-gradient(#ffe296,#eeff96)}"));
        st.background.kind = BackgroundKind.Transparent;
        st.invert = false;
        assertTrue(LibString.contains(engine.renderHtml(s, st, v), "background:transparent}"));
        st.invert = true;
        assertTrue(LibString.contains(engine.renderHtml(s, st, v), "background:transparent;filter:invert(1)}"));
    }

    /// @dev The viewer paints an opaque background and the inversion into its
    ///      canvas, so they go out as data; the CSS background only shows
    ///      until the first draw and is already inverted.
    function test_backgroundData() public view {
        EngineStyle memory st = _style();
        EngineScene memory s = _scene(_triangle(0x336699));
        ViewerOptions memory v = engine.defaultViewer();
        st.background = Background({kind: BackgroundKind.Solid, top: 0x102030, bottom: 0xFFFFFF});
        assertTrue(LibString.contains(engine.renderHtml(s, st, v), ",size:512,bg:[1056816,1056816]}"));
        st.background = Background({kind: BackgroundKind.VerticalGradient, top: 0xFFE296, bottom: 0xEEFF96});
        string memory html = engine.renderHtml(s, st, v);
        assertTrue(LibString.contains(html, ",size:512,bg:[16769686,15662998]}"));
        st.invert = true;
        html = engine.renderHtml(s, st, v);
        assertTrue(LibString.contains(html, ",size:512,bg:[16769686,15662998],inv:1}"));
        assertTrue(LibString.contains(html, "background:linear-gradient(#001d69,#110069)}"));
        assertFalse(LibString.contains(html, "filter:"));
        st.background.kind = BackgroundKind.Transparent;
        html = engine.renderHtml(s, st, v);
        assertTrue(LibString.contains(html, ",size:512}"));
        assertFalse(LibString.contains(html, "inv:"));
    }

    function test_pointLightAndPerspectiveData() public view {
        EngineScene memory s = _scene(_triangle(0x336699));
        s.camera.projection = Projection.Perspective;
        s.camera.near = 1e16;
        s.light = EngineLight({
            kind: LightKind.Point, vector: [int256(1e18), 2e18, 3e18], falloffDistance: 25e17, falloffMax: 125e16
        });
        string memory html = engine.renderHtml(s, _style(), engine.defaultViewer());
        assertTrue(LibString.contains(html, "p:0,fov:35,ex:2000000,n:10000}"));
        assertTrue(LibString.contains(html, ",l:{k:1,v:[1000000,2000000,3000000],fd:2500000,fm:1.25}"));
    }
}

contract TalismanEngineMathTest is Test {
    MathHarness internal m;

    function setUp() public {
        m = new MathHarness();
    }

    function test_normalize() public view {
        int256[3] memory n = m.normalize([int256(3e18), 0, 4e18]);
        assertEq(n[0], 6e17);
        assertEq(n[2], 8e17);
        n = m.normalize([int256(0), 0, 0]);
        assertEq(n[0], 0);
        assertEq(n[1], 0);
        assertEq(n[2], 0);
    }

    function test_faceNormal_windingAndScale() public view {
        int256[3] memory n = m.faceNormal([int256(0), 0, 0], [int256(1e18), 0, 0], [int256(0), 1e18, 0]);
        assertEq(n[2], 1e18);
        n = m.faceNormal([int256(0), 0, 0], [int256(0), 1e18, 0], [int256(1e18), 0, 0]);
        assertEq(n[2], -1e18);
    }

    function test_faceNormal_tinyAndHugeFaces() public view {
        // Edges of 1e-9 units: a WAD cross product would round to zero.
        int256[3] memory n = m.faceNormal([int256(0), 0, 0], [int256(1e9), 0, 0], [int256(0), 1e9, 0]);
        assertEq(n[2], 1e18);
        // Edges of 1e9 units: the raw cross product would overflow when squared.
        n = m.faceNormal([int256(0), 0, 0], [int256(1e27), 0, 0], [int256(0), 0, 1e27]);
        assertEq(n[1], -1e18);
    }

    function test_powInt() public view {
        assertEq(m.powInt(5e17, 0), 1e18);
        assertEq(m.powInt(5e17, 1), 5e17);
        assertEq(m.powInt(5e17, 3), 125e15);
        assertEq(m.powInt(2e18, 10), 1024e18);
        assertEq(m.powInt(0, 4), 0);
    }

    function test_clamp01() public view {
        assertEq(m.clamp01(-1), 0);
        assertEq(m.clamp01(5e17), 5e17);
        assertEq(m.clamp01(2e18), 1e18);
    }

    function test_focalLength() public view {
        assertApproxEqRel(m.focalLength(90e18), int256(1e18), 1e14);
        assertApproxEqRel(m.focalLength(60e18), int256(1732050807568877293), 1e14);
        assertApproxEqRel(m.focalLength(35e18), int256(3171594802363212152), 1e14);
    }

    function test_cross() public view {
        int256[3] memory c = m.cross([int256(1e18), 0, 0], [int256(0), 1e18, 0]);
        assertEq(c[2], 1e18);
    }

    function test_tenths() public view {
        assertEq(m.tenths(0), "0");
        assertEq(m.tenths(5), "0.5");
        assertEq(m.tenths(-5), "-0.5");
        assertEq(m.tenths(2851), "285.1");
        assertEq(m.tenths(-2851), "-285.1");
        assertEq(m.tenths(2850), "285");
    }

    function test_decimal() public view {
        assertEq(m.decimal(0, 6), "0");
        assertEq(m.decimal(15e17, 6), "1.5");
        assertEq(m.decimal(-25e16, 6), "-0.25");
        assertEq(m.decimal(1e12, 6), "0.000001");
        assertEq(m.decimal(1e11, 6), "0");
        assertEq(m.decimal(-1e11, 6), "0");
        assertEq(m.decimal(1234567e12, 6), "1.234567");
        assertEq(m.decimal(1250e15, 3), "1.25");
        assertEq(m.decimal(7e18, 3), "7");
    }

    function test_hexColor() public view {
        assertEq(m.hexColor(0), "#000000");
        assertEq(m.hexColor(0xABCDEF), "#abcdef");
        assertEq(m.hexColor(0x1ABCDEF), "#abcdef");
    }

    function testFuzz_tenthsRoundTrip(int32 v) public view {
        string memory s = m.tenths(v);
        bytes memory b = bytes(s);
        assertGt(b.length, 0);
        assertTrue(v >= 0 ? b[0] != "-" : b[0] == "-");
    }

    function testFuzz_normalizeIsUnit(int64 x, int64 y, int64 z) public view {
        vm.assume(x != 0 || y != 0 || z != 0);
        int256[3] memory n = m.normalize([int256(x) * 1e9, int256(y) * 1e9, int256(z) * 1e9]);
        assertApproxEqAbs(m.length(n), int256(1e18), 1e10);
    }
}

contract TalismanEngineFuzzTest is EngineFixture {
    function testFuzz_renderSvgNeverRevertsOnValidScenes(
        int32[9] memory p,
        uint24[3] memory colors,
        uint8 cull,
        bool wireframe,
        bool perspective
    ) public view {
        EngineScene memory s = _scene(_triangle(0));
        for (uint256 k; k < 3; ++k) {
            s.mesh.vertices[k] = [int256(p[k * 3]) * 1e12, int256(p[k * 3 + 1]) * 1e12, int256(p[k * 3 + 2]) * 1e10];
        }
        s.mesh.colorMode = ColorMode.PerVertex;
        s.mesh.colors = new uint32[](3);
        for (uint256 k; k < 3; ++k) {
            s.mesh.colors[k] = colors[k];
        }
        s.shading = engine.defaultShading();
        s.shading.rim = 5e17;
        if (perspective) {
            s.camera.projection = Projection.Perspective;
            s.camera.near = 1e16;
            s.camera.eye = [int256(0), 0, 10000e18];
        }
        EngineStyle memory st = _style();
        st.cull = CullFace(cull % 3);
        st.wireframe = wireframe;
        string memory svg = engine.renderSvg(s, st);
        assertTrue(LibString.endsWith(svg, "</svg>"));
        _assertAscii(svg);
        assertEq(_count(svg, "<linearGradient"), _count(svg, "</linearGradient>"));
    }

    function testFuzz_cornersStayInsideTheirHull(uint24 a, uint24 b, uint24 c) public view {
        // Unlit, the corner colours are the vertex colours exactly.
        EngineScene memory s = _scene(_triangle(0));
        s.mesh.colorMode = ColorMode.PerVertex;
        s.mesh.colors = new uint32[](3);
        s.mesh.colors[0] = a;
        s.mesh.colors[1] = b;
        s.mesh.colors[2] = c;
        uint32[3][] memory out = engine.shadeCorners(s);
        assertEq(out[0][0], a);
        assertEq(out[0][1], b);
        assertEq(out[0][2], c);
    }
}
