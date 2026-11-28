// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {LibString} from "solady/utils/LibString.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {TalismanEngineV1} from "../src/engine/TalismanEngineV1.sol";
import {TalismanEngineHtmlV1} from "../src/engine/TalismanEngineHtmlV1.sol";
import {TalismanEngineSvgV1} from "../src/engine/TalismanEngineSvgV1.sol";
import {TalismanEngineViewerScript} from "../src/engine/TalismanEngineViewerScript.sol";
import {TalismanEngineInspectorScript} from "../src/engine/TalismanEngineInspectorScript.sol";
import {
    Background,
    BackgroundKind,
    ColorMode,
    CullFace,
    EngineMesh,
    EngineScene,
    EngineStyle,
    ViewerOptions
} from "../src/engine/TalismanEngineTypes.sol";

/// @dev A minimal use of the engine, kept here so it always compiles and
///      draws: a contract of its own that hands the engine a mesh.
contract Pyramid {
    TalismanEngineV1 public immutable engine;

    constructor(TalismanEngineV1 engine_) {
        engine = engine_;
    }

    function scene() public view returns (EngineScene memory) {
        EngineMesh memory mesh;
        // Positions in WAD: 1e18 is one unit. A square base and an apex.
        mesh.vertices = new int256[3][](5);
        mesh.vertices[0] = [int256(-1e18), 0, 1e18];
        mesh.vertices[1] = [int256(1e18), 0, 1e18];
        mesh.vertices[2] = [int256(1e18), 0, -1e18];
        mesh.vertices[3] = [int256(-1e18), 0, -1e18];
        mesh.vertices[4] = [int256(0), 15e17, 0];
        // Counter-clockwise seen from outside: four sides, then the base.
        mesh.faces = new uint256[3][](6);
        mesh.faces[0] = [uint256(0), 1, 4];
        mesh.faces[1] = [uint256(1), 2, 4];
        mesh.faces[2] = [uint256(2), 3, 4];
        mesh.faces[3] = [uint256(3), 0, 4];
        mesh.faces[4] = [uint256(0), 3, 2];
        mesh.faces[5] = [uint256(0), 2, 1];
        // One 0xRRGGBB colour per face.
        mesh.colors = new uint32[](6);
        mesh.colors[0] = 0xE8B04A;
        mesh.colors[1] = 0xD9822B;
        mesh.colors[2] = 0xE8B04A;
        mesh.colors[3] = 0xD9822B;
        mesh.colors[4] = 0x7A4A1C;
        mesh.colors[5] = 0x7A4A1C;
        mesh.colorMode = ColorMode.PerFace;
        // Camera, light and surface: the engine frames the mesh for us.
        return engine.frameScene(mesh);
    }

    function style() public view returns (EngineStyle memory s) {
        s = engine.defaultStyle();
        s.background = Background({kind: BackgroundKind.VerticalGradient, top: 0x241B3A, bottom: 0x05040A});
        s.gouraud = false;
    }

    function image() external view returns (string memory) {
        return engine.renderSvg(scene(), style());
    }

    function viewer() external view returns (string memory) {
        ViewerOptions memory v = engine.defaultViewer();
        v.spinStallMs = 300;
        v.spinEaseMs = 1200;
        return engine.renderHtml(scene(), style(), v);
    }
}

contract EngineExampleTest is Test {
    TalismanEngineV1 internal engine;
    Pyramid internal pyramid;

    function setUp() public {
        address viewerBlob = SSTORE2.write(bytes(TalismanEngineViewerScript.JS));
        address inspectorBlob = SSTORE2.write(bytes(TalismanEngineInspectorScript.JS));
        engine = new TalismanEngineV1(new TalismanEngineHtmlV1(viewerBlob, inspectorBlob), new TalismanEngineSvgV1());
        pyramid = new Pyramid(engine);
    }

    function test_pyramid_drawsAnImageAndAViewer() public view {
        string memory svg = pyramid.image();
        assertTrue(LibString.startsWith(svg, "<svg"));
        assertTrue(LibString.contains(svg, 'stop-color="#241b3a"'));
        string memory html = pyramid.viewer();
        assertTrue(LibString.startsWith(html, "<!DOCTYPE html>"));
        assertTrue(LibString.contains(html, "bg:[2366266,328714]"));
        assertTrue(LibString.contains(html, "window.TalismanEngine={frame:"));
    }

    function test_pyramid_cullsFacesTurnedAway() public view {
        // Back faces are culled: from the upper front right the camera sees
        // two sides and nothing of the base.
        uint256 drawn = LibString.split(pyramid.image(), "<polygon").length - 1;
        assertGt(drawn, 0);
        assertLt(drawn, 6);
    }

    function test_restyle_wireframeOfTheSameScene() public view {
        EngineStyle memory s = engine.defaultStyle();
        s.wireframe = true;
        s.cull = CullFace.None;
        s.strokeWidth = 30;
        string memory svg = engine.renderSvg(pyramid.scene(), s);
        assertTrue(LibString.contains(svg, "<line "));
    }
}
