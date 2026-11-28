// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {IShackled} from "../src/shackled/IShackled.sol";
import {ShackledTalisman} from "../src/shackled/ShackledTalisman.sol";
import {TalismanEngineHtmlV1} from "../src/engine/TalismanEngineHtmlV1.sol";
import {TalismanEngineSvgV1} from "../src/engine/TalismanEngineSvgV1.sol";
import {TalismanEngineV1} from "../src/engine/TalismanEngineV1.sol";
import {TalismanEngineInspectorScript} from "../src/engine/TalismanEngineInspectorScript.sol";
import {TalismanEngineViewerScript} from "../src/engine/TalismanEngineViewerScript.sol";
import {
    BackgroundKind,
    ColorMode,
    CullFace,
    EngineScene,
    EngineStyle,
    LightKind,
    NormalMode,
    Projection,
    Sidedness
} from "../src/engine/TalismanEngineTypes.sol";
import {MockShackled} from "./mocks/MockShackled.sol";

function deployEngine() returns (TalismanEngineV1) {
    return new TalismanEngineV1(
        new TalismanEngineHtmlV1(
            SSTORE2.write(bytes(TalismanEngineViewerScript.JS)), SSTORE2.write(bytes(TalismanEngineInspectorScript.JS))
        ),
        new TalismanEngineSvgV1()
    );
}

contract ShackledTalismanTest is Test {
    MockShackled internal mock;
    ShackledTalisman internal st;

    function setUp() public {
        mock = new MockShackled();
        st = new ShackledTalisman(IShackled(address(mock)), deployEngine());
    }

    function test_tokenURI_isBase64OfTokenJSON() public view {
        assertEq(st.tokenURI(1), string.concat("data:application/json;base64,", Base64.encode(bytes(st.tokenJSON(1)))));
    }

    function test_tokenJSON_carriesNameArtworkAndShackledTraits() public view {
        string memory json = st.tokenJSON(1);
        assertTrue(LibString.startsWith(json, '{"name":"Shackled Genesis #1","description":"'));
        assertTrue(
            LibString.contains(
                json, string.concat('"image":"data:image/svg+xml;base64,', Base64.encode(bytes(st.tokenSVG(1))), '"')
            )
        );
        assertTrue(
            LibString.contains(
                json,
                string.concat('"animation_url":"data:text/html;base64,', Base64.encode(bytes(st.tokenHTML(1))), '"')
            )
        );
        assertTrue(
            LibString.endsWith(
                json,
                string.concat(
                    '"attributes":[',
                    '{"trait_type":"Structure","value":"Extruded"},',
                    '{"trait_type":"Chroma","value":"Vivid Ink"},',
                    '{"trait_type":"Pseudosymmetry","value":"Diagonal"},',
                    '{"trait_type":"Wireframe","value":"Disabled"},',
                    '{"trait_type":"Inversion","value":"Disabled"},',
                    '{"trait_type":"Prisms","value":"1"}]}'
                )
            )
        );
        vm.parseJson(json);
    }

    function test_tokenSVG_paintsShackledBackgroundBehindTheFaces() public view {
        string memory svg = st.tokenSVG(1);
        assertTrue(
            LibString.contains(svg, '<stop offset="0" stop-color="#ffe296"/><stop offset="1" stop-color="#eeff96"/>')
        );
        assertTrue(LibString.contains(svg, '<rect width="512" height="512" fill="url(#bg)"/>'));
        assertFalse(LibString.contains(svg, "filter"));
        assertTrue(LibString.endsWith(svg, "</svg>"));

        // The prism lies along the line of sight: only its near cap faces the
        // camera, in its vertex colour, and every side and the far cap are
        // culled. With nothing to overlap, the cap is drawn whole.
        assertEq(LibString.split(svg, ' fill="#').length - 1, 1);
        assertTrue(
            LibString.contains(
                svg, '<polygon points="187.4,301.7 324.6,301.7 256,187.4" fill="#f7e743" stroke="#f7e743"/>'
            )
        );
        assertFalse(LibString.contains(svg, "<use"));
    }

    function test_tokenSVG_invertsLikeShackled() public {
        mock.setInvert(true);
        string memory svg = st.tokenSVG(1);
        // The background goes out in its own colours; the filter inverts it
        // with everything else.
        assertTrue(
            LibString.contains(svg, '<stop offset="0" stop-color="#ffe296"/><stop offset="1" stop-color="#eeff96"/>')
        );
        assertTrue(LibString.contains(svg, '<filter id="inv"'));
        assertLt(LibString.indexOf(svg, '<g filter="url(#inv)">'), LibString.indexOf(svg, "<rect"));
        assertTrue(LibString.endsWith(svg, "</g>\n</svg>"));
    }

    function test_tokenSVG_wireframeDrawsEveryEdge() public {
        mock.setWireframe(true);
        string memory svg = st.tokenSVG(1);
        // Nothing is culled: Shackled's seven faces, three edges each, cut
        // into pieces of 40 px for ordering, one bitmap pixel wide.
        assertEq(LibString.split(svg, "<line ").length - 1, 63);
        assertEq(LibString.split(svg, "<polygon").length - 1, 0);
        assertTrue(LibString.contains(svg, 'stroke-width="4"'));
    }

    function test_tokenHTML_holdsStillUntilDragged() public view {
        string memory html = st.tokenHTML(1);
        assertTrue(LibString.contains(html, ",vw:{orbit:1,ar:0,spd:0.3,sd:100,se:800,dt:1,pdb:1}"));
        assertTrue(LibString.contains(html, "background:linear-gradient(#ffe296,#eeff96)}"));
        assertTrue(LibString.contains(html, ",bg:[16769686,15662998]}"));
        assertFalse(LibString.contains(html, "invert(1)"));
    }

    function test_tokenHTML_invertsLikeShackled() public {
        mock.setInvert(true);
        string memory html = st.tokenHTML(1);
        // The viewer inverts its canvas, background included; the CSS
        // background shows until the first draw, already inverted.
        assertTrue(LibString.contains(html, ",bg:[16769686,15662998],inv:1}"));
        assertTrue(LibString.contains(html, "background:linear-gradient(#001d69,#110069)}"));
        assertFalse(LibString.contains(html, "filter:"));
    }

    /// @dev The mock's bounds are x -300..300, y -200..300, z -2800..-2400 once
    ///      placed, so the centre is (0, 50, -2600). Vertex 0 (-300, -200,
    ///      -2800) is the minimum on every axis: a bounds pass that aliased it
    ///      would move it and the camera both.
    function test_meshIsRecentredWithoutMovingAnyVertex() public view {
        string memory html = st.tokenHTML(1);
        assertTrue(LibString.contains(html, "v:[-300000,-250000,-200000,"));
        assertTrue(LibString.contains(html, "cam:{e:[0,-50000,2600000],t:[0,-50000,1600000],u:[0,1000000,0],p:0"));
    }

    function test_sceneOf_translatesShackledRules() public view {
        (EngineScene memory s, EngineStyle memory style) = st.sceneOf(1);
        assertEq(s.mesh.vertices.length, 6);
        assertEq(s.mesh.faces.length, 8);
        assertEq(uint256(s.mesh.colorMode), uint256(ColorMode.PerVertex));
        assertEq(s.mesh.colors[0], 0xBBAB07);
        assertEq(s.mesh.colors[3], 0xF7E743);
        // Faces keep Shackled's order and winding; the normals are Shackled's own.
        assertEq(s.mesh.faces[1][1], 3);
        assertEq(uint256(s.mesh.normalMode), uint256(NormalMode.PerFace));

        assertEq(uint256(s.camera.projection), uint256(Projection.Perspective));
        assertEq(s.camera.fov, 4999e16);
        assertEq(s.camera.target[2], s.camera.eye[2] - 1e18);

        assertEq(uint256(style.cull), uint256(CullFace.Back));
        assertEq(uint256(style.background.kind), uint256(BackgroundKind.VerticalGradient));
        assertEq(style.background.top, 0xFFE296);
        assertEq(style.background.bottom, 0xEEFF96);
        assertFalse(style.wireframe);
        assertTrue(style.seams);
        assertTrue(style.gouraud);
    }

    /// @dev The cap's winding normal points at the camera, +z. Shackled lights
    ///      it by the reverse, -z, with x and z swapped: -x.
    function test_sceneOf_normalsAreReversedAndSwapped() public view {
        (EngineScene memory s,) = st.sceneOf(1);
        assertLt(s.mesh.normals[0][0], 0);
        assertEq(s.mesh.normals[0][1], 0);
        assertEq(s.mesh.normals[0][2], 0);
        // A side facing -y has its normal kept on y.
        assertEq(s.mesh.normals[2][0], 0);
        assertGt(s.mesh.normals[2][1], 0);
        assertEq(s.mesh.normals[2][2], 0);
    }

    /// @dev Shackled's back vertices are 0, 1 and 2; the triangle it leaves
    ///      out is wound the other way round from its front, 3, 4, 5. Its
    ///      winding normal points away from the camera, -z; lit by the
    ///      reverse, +z, with x and z swapped: +x.
    function test_sceneOf_addsTheBackTriangleShackledLeavesOut() public view {
        (EngineScene memory s,) = st.sceneOf(1);
        assertEq(s.mesh.faces.length, 8);
        assertEq(s.mesh.faces[7][0], 0);
        assertEq(s.mesh.faces[7][1], 2);
        assertEq(s.mesh.faces[7][2], 1);
        assertGt(s.mesh.normals[7][0], 0);
        assertEq(s.mesh.normals[7][1], 0);
        assertEq(s.mesh.normals[7][2], 0);
    }

    /// @dev Seen from behind, the prism shows its back in the back vertices'
    ///      colour, where Shackled's faces alone leave an opening.
    function test_backTriangleIsDrawnFromBehind() public view {
        (EngineScene memory s, EngineStyle memory style) = st.sceneOf(1);
        s.camera.eye[2] = -s.camera.eye[2];
        s.camera.target = [s.camera.eye[0], s.camera.eye[1], s.camera.eye[2] + 1e18];
        string memory svg = st.engine().renderSvg(s, style);
        assertEq(LibString.split(svg, ' fill="#').length - 1, 1);
        assertTrue(LibString.contains(svg, ' fill="#bbab07"'));
    }

    function test_sceneOf_unlitPieceShowsItsVertexColours() public view {
        (EngineScene memory s,) = st.sceneOf(1);
        assertEq(uint256(s.shading.sidedness), uint256(Sidedness.Absolute));
        assertEq(s.shading.emission, 1e18);
        assertEq(s.shading.specular, 0);
        assertEq(s.shading.diffuseLight, 0);
        // No light position: the light shines straight ahead.
        assertEq(s.light.vector[2], -1e18);
    }

    function test_sceneOf_genesisLighting() public {
        mock.setGenesisLighting([int256(255), 200, 100]);
        (EngineScene memory s,) = st.sceneOf(1);
        assertEq(uint256(s.light.kind), uint256(LightKind.Directional));
        assertEq(s.light.vector[0], 50e18);
        assertEq(s.light.vector[1], 0);
        // 2000 / 2500 rounds to nothing in Shackled's integer division.
        assertEq(s.shading.diffuseLight, 0);
        assertEq(s.shading.ambientLight, 0);
        assertEq(s.shading.specular, 12e17);
        assertEq(s.shading.shininess, 10);
        assertEq(s.shading.highlightColor, 0xFFC864);
        assertFalse(s.shading.highlightOver);
    }

    function test_sceneOf_wireframe() public {
        mock.setWireframe(true);
        (EngineScene memory s, EngineStyle memory style) = st.sceneOf(1);
        // Shackled's faces already draw every edge of the back triangle.
        assertEq(s.mesh.faces.length, 7);
        assertTrue(style.wireframe);
        assertFalse(style.seams);
        assertEq(uint256(style.cull), uint256(CullFace.None));
        assertEq(style.strokeWidth, 40);
    }

    function test_outputsAreAscii() public {
        _assertAscii(st.tokenJSON(1));
        mock.setInvert(true);
        mock.setWireframe(true);
        mock.setGenesisLighting([int256(255), 255, 255]);
        _assertAscii(st.tokenJSON(1));
    }

    function test_unmintedTokenReverts() public {
        vm.expectRevert(abi.encodeWithSelector(ShackledTalisman.TokenDoesNotExist.selector, 2));
        st.tokenURI(2);
        vm.expectRevert(abi.encodeWithSelector(ShackledTalisman.TokenDoesNotExist.selector, 2));
        st.tokenSVG(2);
        vm.expectRevert(abi.encodeWithSelector(ShackledTalisman.TokenDoesNotExist.selector, 2));
        st.tokenHTML(2);
        vm.expectRevert(abi.encodeWithSelector(ShackledTalisman.TokenDoesNotExist.selector, 2));
        st.sceneOf(2);
    }

    function _assertAscii(string memory s) internal pure {
        bytes memory b = bytes(s);
        for (uint256 i; i < b.length; ++i) {
            assertLt(uint8(b[i]), 0x80);
        }
    }
}

/// @dev Renders a real piece from the live Shackled contract through the
///      engine. Skipped without MAINNET_RPC_URL. Read-only: the fork is local.
contract ShackledTalismanForkTest is Test {
    address constant SHACKLED = 0x947600aD1AD2fADF88faF7d30193D363208fC76D;

    ShackledTalisman internal st;

    function setUp() public {
        string memory rpc = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
        }
        vm.createSelectFork(rpc, 26_050_000);
        st = new ShackledTalisman(IShackled(SHACKLED), deployEngine());
    }

    function test_fork_rendersGenesisPiece() public view {
        string memory json = st.tokenJSON(0);
        vm.parseJson(json);
        assertTrue(LibString.startsWith(json, '{"name":"Shackled Genesis #0"'));
        assertTrue(LibString.contains(json, '"animation_url":"data:text/html;base64,'));
        assertGt(LibString.split(st.tokenSVG(0), "<polygon").length - 1, 0);
    }

    function test_fork_genesisLightingCarriesOver() public view {
        (EngineScene memory s,) = st.sceneOf(0);
        assertEq(s.shading.specular, 12e17);
        assertEq(s.shading.diffuseLight, 0);
        assertEq(s.light.vector[0], 50e18);
    }

    function test_fork_everyPrismGetsItsBackTriangle() public view {
        (EngineScene memory s,) = st.sceneOf(0);
        assertEq(s.mesh.faces.length, s.mesh.vertices.length / 6 * 8);
    }
}
