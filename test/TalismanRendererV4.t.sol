// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {ITalismanHost} from "../src/ITalismanHost.sol";
import {TalismanCore} from "../src/TalismanCore.sol";
import {TalismanForms} from "../src/TalismanForms.sol";
import {TalismanGeneratorV2} from "../src/TalismanGeneratorV2.sol";
import {TalismanLiteHtmlRenderer} from "../src/TalismanLiteHtmlRenderer.sol";
import {TalismanLitMaterials} from "../src/TalismanLitMaterials.sol";
import {TalismanMaterials, MATERIAL_COUNT} from "../src/TalismanMaterials.sol";
import {TalismanRendererV3} from "../src/TalismanRendererV3.sol";
import {TalismanRendererV4} from "../src/TalismanRendererV4.sol";
import {TalismanStlRendererV2} from "../src/TalismanStlRendererV2.sol";
import {TalismanSvgRendererV3} from "../src/TalismanSvgRendererV3.sol";
import {TalismanTransformationLib} from "../src/TalismanTransformationLib.sol";
import {TalismanVertexLitHtmlRenderer} from "../src/TalismanVertexLitHtmlRenderer.sol";
import {TalismanVertexLitViewerScript} from "../src/TalismanVertexLitViewerScript.sol";
import {TalismanEngineHtmlV1} from "../src/engine/TalismanEngineHtmlV1.sol";
import {TalismanEngineSvgV1} from "../src/engine/TalismanEngineSvgV1.sol";
import {TalismanEngineV1} from "../src/engine/TalismanEngineV1.sol";
import {TalismanEngineInspectorScript} from "../src/engine/TalismanEngineInspectorScript.sol";
import {TalismanEngineViewerScript} from "../src/engine/TalismanEngineViewerScript.sol";
import {
    ColorMode,
    CullFace,
    EngineScene,
    EngineStyle,
    LightKind,
    NormalMode,
    Projection,
    Sidedness
} from "../src/engine/TalismanEngineTypes.sol";

contract V4Host is ITalismanHost {
    address public owner;
    mapping(uint256 => uint256[]) internal _cores;

    constructor(address owner_) {
        owner = owner_;
    }

    function setCores(uint256 tokenId, uint256[] memory cores) external {
        _cores[tokenId] = cores;
    }

    function coresOf(uint256 tokenId) external view returns (uint256[] memory) {
        return _cores[tokenId];
    }
}

contract TalismanRendererV4Test is Test {
    address internal constant OWNER = address(0xA11CE);

    V4Host internal host;
    TalismanMaterials internal mats;
    TalismanGeneratorV2 internal gen;
    TalismanEngineV1 internal engine;
    TalismanStlRendererV2 internal stl;
    TalismanRendererV4 internal v4;
    TalismanRendererV3 internal v3;

    uint8 internal constant AMETHYST = 3;
    TalismanForms.ShapeForm internal constant BRILLIANT = TalismanForms.ShapeForm.Brilliant;

    function setUp() public {
        mats = new TalismanMaterials();
        gen = new TalismanGeneratorV2();
        engine = new TalismanEngineV1(
            new TalismanEngineHtmlV1(
                SSTORE2.write(bytes(TalismanEngineViewerScript.JS)),
                SSTORE2.write(bytes(TalismanEngineInspectorScript.JS))
            ),
            new TalismanEngineSvgV1()
        );
        host = new V4Host(OWNER);
        stl = new TalismanStlRendererV2(mats, gen);
        v4 = new TalismanRendererV4(mats, gen, engine, stl, ITalismanHost(address(host)), _v4Config(false, false));
        v3 = new TalismanRendererV3(
            mats,
            gen,
            new TalismanSvgRendererV3(),
            new TalismanLiteHtmlRenderer(),
            new TalismanVertexLitHtmlRenderer(SSTORE2.write(bytes(TalismanVertexLitViewerScript.JS))),
            ITalismanHost(address(0)),
            _v3Config()
        );
    }

    function test_wiring() public view {
        assertEq(address(v4.materials()), address(mats));
        assertEq(address(v4.generator()), address(gen));
        assertEq(address(v4.engine()), address(engine));
        assertEq(address(v4.stlRenderer()), address(stl));
        assertEq(address(v4.host()), address(host));
    }

    function test_config_startsAsGiven() public view {
        assertFalse(v4.config().inspector);
        assertFalse(v4.config().gouraud);
        assertTrue(v4.config().orbit);
        assertFalse(v4.configFrozen());
    }

    function test_setMetadataConfig_byHostOwner() public {
        vm.expectEmit(address(v4));
        emit TalismanRendererV4.MetadataConfigUpdated(_v4Config(true, false));
        vm.prank(OWNER);
        v4.setMetadataConfig(_v4Config(true, false));
        assertTrue(v4.config().inspector);
    }

    function test_setMetadataConfig_rejectsOthers() public {
        vm.expectRevert(TalismanRendererV4.NotHostOwner.selector);
        v4.setMetadataConfig(_v4Config(true, false));
    }

    function test_freezeConfig_isFinal() public {
        vm.expectRevert(TalismanRendererV4.NotHostOwner.selector);
        v4.freezeConfig();

        vm.startPrank(OWNER);
        vm.expectEmit(address(v4));
        emit TalismanRendererV4.MetadataConfigFrozen();
        v4.freezeConfig();
        assertTrue(v4.configFrozen());

        vm.expectRevert(TalismanRendererV4.ConfigIsFrozen.selector);
        v4.setMetadataConfig(_v4Config(true, false));
        vm.expectRevert(TalismanRendererV4.ConfigIsFrozen.selector);
        v4.freezeConfig();
        vm.stopPrank();
    }

    function test_inspector_followsTheConfig() public {
        string memory off = v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        assertFalse(LibString.contains(off, TalismanEngineInspectorScript.JS));

        vm.prank(OWNER);
        v4.setMetadataConfig(_v4Config(true, false));
        string memory on = v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        assertTrue(
            LibString.endsWith(
                on, string.concat("</script><script>", TalismanEngineInspectorScript.JS, "</script></body></html>")
            )
        );
        string memory json =
            string(Base64.decode(LibString.slice(v4.tokenURIFromTraits(7, AMETHYST, BRILLIANT, 3, 0x1234, true), 29)));
        assertTrue(LibString.contains(json, Base64.encode(bytes(on))));
    }

    function test_tokenURI_document() public view {
        string memory uri = v4.tokenURIFromTraits(7, AMETHYST, BRILLIANT, 3, 0x1234, true);
        assertTrue(LibString.startsWith(uri, "data:application/json;base64,"));
        string memory json = string(Base64.decode(LibString.slice(uri, 29)));
        vm.parseJson(json);
        assertTrue(LibString.startsWith(json, '{"name":"Talisman #7","image":"data:image/svg+xml;base64,'));
        assertTrue(
            LibString.contains(
                json,
                string.concat(
                    '"image":"data:image/svg+xml;base64,',
                    Base64.encode(bytes(v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234))),
                    '"'
                )
            )
        );
        assertTrue(
            LibString.contains(
                json,
                string.concat(
                    '"animation_url":"data:text/html;base64,',
                    Base64.encode(bytes(v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234))),
                    '"'
                )
            )
        );
        assertTrue(
            LibString.endsWith(
                json,
                string.concat(
                    '"external_url":"https://talismans.tokenfox.art/7","background_color":"000000","attributes":[',
                    '{"trait_type":"Material","value":"Amethyst"},',
                    '{"trait_type":"Essence","value":"Lithic"},',
                    '{"trait_type":"Form","value":"Brilliant"},',
                    '{"trait_type":"Tier","value":"Fine"},',
                    '{"trait_type":"Cores","value":"3"}]}'
                )
            )
        );
    }

    function test_tokenURI_rockReadsAsBoulder() public view {
        string memory json = string(
            Base64.decode(LibString.slice(v4.tokenURIFromTraits(1, 0, TalismanForms.ShapeForm.Rock, 1, 9, false), 29))
        );
        assertTrue(LibString.contains(json, '{"trait_type":"Form","value":"Boulder"}'));
    }

    function test_unrevealedURI() public {
        string memory json = string(Base64.decode(LibString.slice(v4.unrevealedURI(5), 29)));
        vm.parseJson(json);
        assertTrue(LibString.startsWith(json, '{"name":"Talisman #5","image":"data:image/svg+xml;base64,'));
        assertTrue(
            LibString.endsWith(json, '","external_url":"https://talismans.tokenfox.art/5","background_color":"000000"}')
        );
        assertEq(json, string(Base64.decode(LibString.slice(_v3Like().unrevealedURI(5), 29))));
    }

    function test_image_isTheEngineDrawingTheScene() public view {
        string memory svg = v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        EngineStyle memory st = engine.defaultStyle();
        st.pieceSize = 0;
        st.gouraud = false;
        assertEq(svg, engine.renderSvg(v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), st));
        assertTrue(LibString.contains(svg, '<rect width="512" height="512" fill="#000000"/>'));
    }

    /// @dev Off, each face is one colour: no gradient, no additive corner
    ///      layers. On, the faces blend again, in the image and the viewer.
    function test_gouraud_followsTheConfig() public {
        string memory flat = v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        assertFalse(LibString.contains(flat, "<linearGradient"));
        assertFalse(LibString.contains(flat, "plus-lighter"));
        assertTrue(LibString.contains(v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), ",st:{cull:1,g:0,"));

        vm.prank(OWNER);
        v4.setMetadataConfig(_v4Config(false, true));
        EngineStyle memory st = engine.defaultStyle();
        st.pieceSize = 0;
        string memory blended = v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        assertEq(blended, engine.renderSvg(v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), st));
        assertTrue(LibString.contains(blended, "<linearGradient"));
        assertTrue(LibString.contains(v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), ",st:{cull:1,g:1,"));
    }

    /// @dev The kill switch for the viewer's drag: off, the viewer skips its
    ///      drag handlers and only spins.
    function test_orbit_followsTheConfig() public {
        assertTrue(LibString.contains(v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), ",vw:{orbit:1,ar:1,"));

        TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
        c.orbit = false;
        vm.prank(OWNER);
        v4.setMetadataConfig(c);
        assertFalse(v4.config().orbit);
        assertTrue(LibString.contains(v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), ",vw:{orbit:0,ar:1,"));
    }

    function test_viewer_spinsAfterAPause() public view {
        string memory html = v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        // As RendererV3 is configured on mainnet, drawing buffer kept.
        assertTrue(LibString.contains(html, ",vw:{orbit:1,ar:1,spd:0.3,sd:100,se:800,dt:1,pdb:1}"));
        assertTrue(LibString.contains(html, "background:#000000}"));
    }

    function test_stl_isV3s() public view {
        assertEq(v4.stlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), v3.stlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234));
    }

    function test_scene_meshKeepsTheGeneratorsFacets() public view {
        EngineScene memory s = v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        TalismanGeneratorV2.Talisman memory tal = gen.generate(
            mats.getMaterial(AMETHYST), AMETHYST, BRILLIANT, 3, TalismanGeneratorV2.FacetTier.Fine, 0x1234
        );
        assertEq(s.mesh.faces.length, tal.triangles.length);
        assertEq(s.mesh.vertices.length, tal.triangles.length * 3);
        assertEq(uint256(s.mesh.colorMode), uint256(ColorMode.PerFace));
        assertEq(uint256(s.mesh.normalMode), uint256(NormalMode.Geometric));
        for (uint256 i; i < tal.triangles.length; ++i) {
            assertEq(s.mesh.colors[i], tal.materials[tal.triangles[i].materialId].color);
            assertEq(s.mesh.vertices[i * 3][0], tal.triangles[i].p1.x);
            assertEq(s.mesh.vertices[i * 3 + 2][2], tal.triangles[i].p3.z);
        }
    }

    function test_scene_cameraAndLightFollowTheTalisman() public view {
        EngineScene memory s = v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        TalismanGeneratorV2.Talisman memory tal = gen.generate(
            mats.getMaterial(AMETHYST), AMETHYST, BRILLIANT, 3, TalismanGeneratorV2.FacetTier.Fine, 0x1234
        );
        int256 distance = (tal.maxRadius * 4230) / 1000;
        assertEq(uint256(s.camera.projection), uint256(Projection.Perspective));
        assertEq(s.camera.fov, 35e18);
        assertEq(s.camera.eye[0], (distance * 2910) / 4230);
        assertEq(s.camera.eye[1], (distance * 970) / 4230);
        assertEq(s.camera.eye[0], s.camera.eye[2]);
        assertEq(s.camera.target[0], 0);

        assertEq(uint256(s.light.kind), uint256(LightKind.Point));
        assertEq(s.light.vector[0], (s.camera.eye[0] * 62e16) / 1e18);
        assertEq(s.light.falloffDistance, (distance * 62e16) / 1e18);
        assertEq(s.light.falloffMax, 125e16);
    }

    function test_scene_shadingTakesTheMaterialsLitProfile() public view {
        EngineScene memory s = v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        TalismanMaterials.Material memory m = mats.getMaterial(AMETHYST);
        TalismanLitMaterials.LitParams memory lit = _lit(AMETHYST);
        assertEq(uint256(s.shading.sidedness), uint256(Sidedness.TwoSided));
        assertEq(s.shading.emission, lit.glow + m.emissive + (m.reflectance * m.ambient) / 1e18);
        assertEq(s.shading.diffuse, (m.reflectance * (1e18 - m.ambient)) / 1e18);
        assertEq(s.shading.wrap, lit.wrap);
        assertEq(s.shading.specular, (lit.specularGain * m.reflectance) / 1e18);
        assertEq(s.shading.shininess, lit.shininess);
        assertEq(s.shading.rim, lit.rimGain);
        assertEq(s.shading.rimPower, lit.rimPower);
        assertEq(s.shading.highlightTint, lit.tint);
        assertTrue(s.shading.highlightOver);
        assertEq(s.shading.highlightColor, 0xFFFFFF);
    }

    /// @dev Front faces only: a closed mesh never shows its inside.
    function test_image_cullsBackFaces() public view {
        EngineScene memory s = v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        string memory culled = v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        string memory all = engine.renderSvg(s, _style(CullFace.None));
        assertLt(bytes(culled).length, bytes(all).length);
    }

    function test_everyMaterialRenders() public view {
        for (uint8 id; id < MATERIAL_COUNT; ++id) {
            uint8 cores = mats.getMaterial(id).essence == TalismanMaterials.Essence.Mythic ? 2 : 1;
            string memory svg = v4.imageFromTraits(id, BRILLIANT, cores, uint16(id) * 97);
            assertTrue(LibString.endsWith(svg, "</svg>"));
        }
    }

    function test_everyFormAndTierRenders() public view {
        for (uint256 f; f < 14; ++f) {
            for (uint8 cores = 1; cores <= 4; ++cores) {
                string memory svg =
                    v4.imageFromTraits(AMETHYST, TalismanForms.ShapeForm(f), cores, uint16(f * 31 + cores));
                assertGt(LibString.split(svg, "<polygon").length, 5);
                _assertAscii(svg);
            }
        }
    }

    function test_tokenURIGasStaysModest() public view {
        uint256 g = gasleft();
        v4.tokenURIFromTraits(1, AMETHYST, TalismanForms.ShapeForm.Cluster, 4, 0xBEEF, false);
        assertLt(g - gasleft(), 20_000_000);
    }

    // --- parity with RendererV3 ----------------------------------------------

    function test_config_carriesEveryV3Field() public view {
        TalismanRendererV4.MetadataConfig memory c = v4.config();
        TalismanRendererV3.MetadataConfig memory m = _mainnetV3Config();
        assertEq(abi.encode(_asV3(c)), abi.encode(m));
        assertFalse(c.inspector);
        assertFalse(c.gouraud);
    }

    /// @dev Everything but the artwork matches RendererV3 under the same
    ///      config: name, links, background and every trait, for a pure and a
    ///      Mythic talisman whose stored cores reproduce the traits, and for a
    ///      preview the cores do not describe.
    function test_document_matchesV3OutsideTheArtwork() public {
        TalismanRendererV3 ref = _v3Like();

        uint256[] memory one = new uint256[](1);
        one[0] = TalismanCore.pack(AMETHYST, uint8(BRILLIANT), 0x1234);
        host.setCores(7, one);
        _assertSameDocument(ref, 7, AMETHYST, BRILLIANT, 1, 0x1234, true);
        _assertSameDocument(ref, 7, AMETHYST, BRILLIANT, 3, 0x1234, false);

        (uint8 lithic, uint8 lumic) = _onePerPole();
        uint256[] memory mythic = new uint256[](4);
        mythic[0] = TalismanCore.pack(lithic, uint8(BRILLIANT), 0x0101);
        mythic[1] = TalismanCore.pack(lumic, uint8(BRILLIANT), 0x0202);
        mythic[2] = TalismanCore.pack(lithic, uint8(BRILLIANT), 0x0303);
        mythic[3] = TalismanCore.pack(lumic, uint8(BRILLIANT), 0x0404);
        host.setCores(9, mythic);
        uint8 mid = TalismanTransformationLib.deriveMaterialId(mats, mythic);
        TalismanForms.ShapeForm form = TalismanTransformationLib.deriveShapeForm(mythic);
        string memory json = _assertSameDocument(ref, 9, mid, form, 4, 0x0505, false);
        assertTrue(LibString.contains(json, '{"trait_type":"Cores","value":"2 + 2"}'));
        assertTrue(LibString.contains(json, '"trait_type":"Lithic Kind"'));
        assertTrue(LibString.contains(json, '{"trait_type":"Lumic Core II","value":"0x0404"}'));

        assertEq(abi.encode(v4.coreFacetsOf(9, mid, form, 4)), abi.encode(ref.coreFacetsOf(9, mid, form, 4)));
        assertEq(abi.encode(v4.mergeKindsOf(9, mid, form, 4)), abi.encode(ref.mergeKindsOf(9, mid, form, 4)));
        assertEq(
            abi.encode(v4.mergeKindsOf(7, AMETHYST, BRILLIANT, 1)),
            abi.encode(ref.mergeKindsOf(7, AMETHYST, BRILLIANT, 1))
        );
    }

    function test_document_everySwitchMatchesV3() public {
        uint256[] memory one = new uint256[](1);
        one[0] = TalismanCore.pack(AMETHYST, uint8(BRILLIANT), 0x1234);
        host.setCores(7, one);
        for (uint256 bits; bits < 64; ++bits) {
            TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
            c.externalUrlEnabled = bits & 1 != 0;
            c.backgroundColorEnabled = bits & 2 != 0;
            c.descriptionEnabled = bits & 4 != 0;
            c.description = "Test description.";
            c.chromaTrait = bits & 8 != 0;
            c.seedTrait = bits & 16 != 0;
            c.genesisTrait = bits & 32 != 0;
            c.coreKindTrait = bits & 1 == 0;
            c.coreSeedTrait = bits & 2 == 0;
            vm.prank(OWNER);
            v4.setMetadataConfig(c);
            TalismanRendererV3 ref = new TalismanRendererV3(
                mats,
                gen,
                new TalismanSvgRendererV3(),
                new TalismanLiteHtmlRenderer(),
                new TalismanVertexLitHtmlRenderer(SSTORE2.write(bytes(TalismanVertexLitViewerScript.JS))),
                ITalismanHost(address(host)),
                _asV3(c)
            );
            _assertSameDocument(ref, 7, AMETHYST, BRILLIANT, 1, 0x1234, bits & 4 == 0);
            assertEq(v4.unrevealedURI(7), ref.unrevealedURI(7));
        }
    }

    function test_externalUrl_stopsAtItsExpiry() public {
        vm.warp(1811030400);
        string memory json =
            string(Base64.decode(LibString.slice(v4.tokenURIFromTraits(7, AMETHYST, BRILLIANT, 3, 0x1234, true), 29)));
        assertFalse(LibString.contains(json, "external_url"));
    }

    function test_config_rejectsWhatV3Rejects() public {
        TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
        c.urlPrefix = "https://a b/";
        vm.prank(OWNER);
        vm.expectRevert(TalismanRendererV4.InvalidUrlComponent.selector);
        v4.setMetadataConfig(c);

        c = _v4Config(false, false);
        c.urlPrefix = "";
        vm.prank(OWNER);
        vm.expectRevert(TalismanRendererV4.ExternalUrlEnabledWithoutPrefix.selector);
        v4.setMetadataConfig(c);

        c = _v4Config(false, false);
        c.description = 'say "hi"';
        vm.prank(OWNER);
        vm.expectRevert(TalismanRendererV4.InvalidDescription.selector);
        v4.setMetadataConfig(c);

        c = _v4Config(false, false);
        c.descriptionEnabled = true;
        vm.prank(OWNER);
        vm.expectRevert(TalismanRendererV4.DescriptionEnabledWithoutText.selector);
        v4.setMetadataConfig(c);

        c = _v4Config(false, false);
        c.urlSuffix = "x\\";
        vm.expectRevert(TalismanRendererV4.InvalidUrlComponent.selector);
        new TalismanRendererV4(mats, gen, engine, stl, ITalismanHost(address(host)), c);
    }

    // --- artwork switches ------------------------------------------------------

    function test_seamStroke_followsTheConfig() public {
        string memory on = v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        assertTrue(LibString.contains(on, "stroke-linejoin"));
        TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
        c.seamStroke = false;
        vm.prank(OWNER);
        v4.setMetadataConfig(c);
        assertFalse(LibString.contains(v4.imageFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), "stroke-linejoin"));
    }

    function test_viewerSwitches_followTheConfig() public {
        TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
        c.preserveDrawingBuffer = false;
        c.spinEase = false;
        vm.prank(OWNER);
        v4.setMetadataConfig(c);
        assertTrue(
            LibString.contains(
                v4.htmlFromTraits(AMETHYST, BRILLIANT, 3, 0x1234), ",vw:{orbit:1,ar:1,spd:0.3,sd:0,se:0,dt:1,pdb:0}"
            )
        );
    }

    /// @dev Off keeps the material's own brightness and glow but drops the
    ///      wrap, the highlight and the rim, as the inspector's flat light.
    function test_perVertexLighting_offDropsTheLitProfile() public {
        TalismanRendererV4.MetadataConfig memory c = _v4Config(false, false);
        c.perVertexLighting = false;
        vm.prank(OWNER);
        v4.setMetadataConfig(c);
        EngineScene memory s = v4.sceneFromTraits(AMETHYST, BRILLIANT, 3, 0x1234);
        TalismanMaterials.Material memory m = mats.getMaterial(AMETHYST);
        TalismanLitMaterials.LitParams memory lit = _lit(AMETHYST);
        assertEq(s.shading.emission, lit.glow + m.emissive + (m.reflectance * m.ambient) / 1e18);
        assertEq(s.shading.wrap, 0);
        assertEq(s.shading.specular, 0);
        assertEq(s.shading.rim, 0);
    }

    function _assertSameDocument(
        TalismanRendererV3 ref,
        uint256 id,
        uint8 materialId,
        TalismanForms.ShapeForm form,
        uint8 cores,
        uint16 seed,
        bool genesis
    ) internal view returns (string memory a) {
        a = _withoutArtwork(v4.tokenURIFromTraits(id, materialId, form, cores, seed, genesis));
        string memory b = _withoutArtwork(ref.tokenURIFromTraits(id, materialId, form, cores, seed, genesis));
        assertEq(a, b);
    }

    function _withoutArtwork(string memory uri) internal pure returns (string memory json) {
        json = string(Base64.decode(LibString.slice(uri, 29)));
        vm.parseJson(json);
        json = _cutValue(json, '"image":"');
        json = _cutValue(json, '"animation_url":"');
    }

    function _cutValue(string memory json, string memory key) internal pure returns (string memory) {
        uint256 at = LibString.indexOf(json, key);
        assertTrue(at != LibString.NOT_FOUND);
        uint256 from = at + bytes(key).length;
        uint256 to = LibString.indexOf(json, '"', from);
        return string.concat(LibString.slice(json, 0, from), LibString.slice(json, to));
    }

    function _onePerPole() internal view returns (uint8 lithic, uint8 lumic) {
        bool haveLithic;
        bool haveLumic;
        for (uint8 id; id < 32 && !(haveLithic && haveLumic); ++id) {
            (TalismanMaterials.Essence e,) = mats.elementOf(id);
            if (e == TalismanMaterials.Essence.Lithic && !haveLithic) {
                (lithic, haveLithic) = (id, true);
            } else if (e == TalismanMaterials.Essence.Lumic && !haveLumic) {
                (lumic, haveLumic) = (id, true);
            }
        }
        assertTrue(haveLithic && haveLumic);
    }

    function _v3Like() internal returns (TalismanRendererV3) {
        return new TalismanRendererV3(
            mats,
            gen,
            new TalismanSvgRendererV3(),
            new TalismanLiteHtmlRenderer(),
            new TalismanVertexLitHtmlRenderer(SSTORE2.write(bytes(TalismanVertexLitViewerScript.JS))),
            ITalismanHost(address(host)),
            _mainnetV3Config()
        );
    }

    /// @dev RendererV3's config as read from mainnet on 2026-09-26.
    function _mainnetV3Config() internal pure returns (TalismanRendererV3.MetadataConfig memory) {
        return TalismanRendererV3.MetadataConfig({
            externalUrlEnabled: true,
            urlPrefix: "https://talismans.tokenfox.art/",
            urlSuffix: "",
            urlExpiresAt: 1811030400,
            backgroundColorEnabled: true,
            backgroundColor: bytes3(0x000000),
            descriptionEnabled: false,
            description: "",
            chromaTrait: false,
            seedTrait: false,
            genesisTrait: false,
            coreKindTrait: true,
            coreSeedTrait: true,
            seamStroke: true,
            preserveDrawingBuffer: true,
            perVertexLighting: true,
            spinEase: true,
            spinStallMs: 100,
            spinEaseMs: 800
        });
    }

    function _v4Config(bool inspector, bool gouraud) internal pure returns (TalismanRendererV4.MetadataConfig memory) {
        TalismanRendererV3.MetadataConfig memory m = _mainnetV3Config();
        return TalismanRendererV4.MetadataConfig({
            externalUrlEnabled: m.externalUrlEnabled,
            urlPrefix: m.urlPrefix,
            urlSuffix: m.urlSuffix,
            urlExpiresAt: m.urlExpiresAt,
            backgroundColorEnabled: m.backgroundColorEnabled,
            backgroundColor: m.backgroundColor,
            descriptionEnabled: m.descriptionEnabled,
            description: m.description,
            chromaTrait: m.chromaTrait,
            seedTrait: m.seedTrait,
            genesisTrait: m.genesisTrait,
            coreKindTrait: m.coreKindTrait,
            coreSeedTrait: m.coreSeedTrait,
            seamStroke: m.seamStroke,
            preserveDrawingBuffer: m.preserveDrawingBuffer,
            perVertexLighting: m.perVertexLighting,
            spinEase: m.spinEase,
            spinStallMs: m.spinStallMs,
            spinEaseMs: m.spinEaseMs,
            inspector: inspector,
            gouraud: gouraud,
            orbit: true
        });
    }

    function _asV3(TalismanRendererV4.MetadataConfig memory c)
        internal
        pure
        returns (TalismanRendererV3.MetadataConfig memory)
    {
        return TalismanRendererV3.MetadataConfig({
            externalUrlEnabled: c.externalUrlEnabled,
            urlPrefix: c.urlPrefix,
            urlSuffix: c.urlSuffix,
            urlExpiresAt: c.urlExpiresAt,
            backgroundColorEnabled: c.backgroundColorEnabled,
            backgroundColor: c.backgroundColor,
            descriptionEnabled: c.descriptionEnabled,
            description: c.description,
            chromaTrait: c.chromaTrait,
            seedTrait: c.seedTrait,
            genesisTrait: c.genesisTrait,
            coreKindTrait: c.coreKindTrait,
            coreSeedTrait: c.coreSeedTrait,
            seamStroke: c.seamStroke,
            preserveDrawingBuffer: c.preserveDrawingBuffer,
            perVertexLighting: c.perVertexLighting,
            spinEase: c.spinEase,
            spinStallMs: c.spinStallMs,
            spinEaseMs: c.spinEaseMs
        });
    }

    function _style(CullFace cull) internal view returns (EngineStyle memory st) {
        st = engine.defaultStyle();
        st.cull = cull;
    }

    function _lit(uint8 id) internal pure returns (TalismanLitMaterials.LitParams memory) {
        return TalismanLitMaterials.params(id);
    }

    function _assertAscii(string memory s) internal pure {
        bytes memory b = bytes(s);
        for (uint256 i; i < b.length; ++i) {
            assertLt(uint8(b[i]), 0x80);
        }
    }

    function _v3Config() internal pure returns (TalismanRendererV3.MetadataConfig memory) {
        return TalismanRendererV3.MetadataConfig({
            externalUrlEnabled: false,
            urlPrefix: "",
            urlSuffix: "",
            urlExpiresAt: 0,
            backgroundColorEnabled: false,
            backgroundColor: bytes3(0),
            descriptionEnabled: false,
            description: "",
            chromaTrait: false,
            seedTrait: false,
            genesisTrait: false,
            coreKindTrait: false,
            coreSeedTrait: false,
            seamStroke: true,
            preserveDrawingBuffer: false,
            perVertexLighting: true,
            spinEase: true,
            spinStallMs: 100,
            spinEaseMs: 800
        });
    }
}

interface IForkTalismans {
    function owner() external view returns (address);
    function renderer() external view returns (address);
    function setRenderer(address renderer) external;
    function tokenURI(uint256 tokenId) external view returns (string memory);
    function genesisMinted() external view returns (uint256);
    function nextTransformId() external view returns (uint256);
}

/// @dev On a mainnet fork, V4 deployed with RendererV3's live config writes
///      the same document as the live RendererV3 for real tokens, bar the
///      artwork. Skipped without MAINNET_RPC_URL. Read-only: the fork is local.
contract TalismanRendererV4ForkTest is Test {
    IForkTalismans internal constant TALISMANS = IForkTalismans(0x724D5bEffe9A84a87AD1Af83713F80600E5f5774);

    TalismanRendererV4 internal v4;

    function setUp() public {
        string memory rpc = vm.envOr("MAINNET_RPC_URL", string(""));
        if (bytes(rpc).length == 0) {
            vm.skip(true);
        }
        vm.createSelectFork(rpc, 26_490_000);
        TalismanRendererV3 v3 = TalismanRendererV3(TALISMANS.renderer());
        require(bytes(v3.config().urlPrefix).length != 0, "live renderer is not RendererV3");
        TalismanRendererV3.MetadataConfig memory m = v3.config();
        TalismanRendererV4.MetadataConfig memory c = TalismanRendererV4.MetadataConfig({
            externalUrlEnabled: m.externalUrlEnabled,
            urlPrefix: m.urlPrefix,
            urlSuffix: m.urlSuffix,
            urlExpiresAt: m.urlExpiresAt,
            backgroundColorEnabled: m.backgroundColorEnabled,
            backgroundColor: m.backgroundColor,
            descriptionEnabled: m.descriptionEnabled,
            description: m.description,
            chromaTrait: m.chromaTrait,
            seedTrait: m.seedTrait,
            genesisTrait: m.genesisTrait,
            coreKindTrait: m.coreKindTrait,
            coreSeedTrait: m.coreSeedTrait,
            seamStroke: m.seamStroke,
            preserveDrawingBuffer: m.preserveDrawingBuffer,
            perVertexLighting: m.perVertexLighting,
            spinEase: m.spinEase,
            spinStallMs: m.spinStallMs,
            spinEaseMs: m.spinEaseMs,
            inspector: false,
            gouraud: false,
            orbit: true
        });
        TalismanMaterials mats = v3.materials();
        TalismanGeneratorV2 gen = v3.generator();
        v4 = new TalismanRendererV4(
            mats,
            gen,
            new TalismanEngineV1(
                new TalismanEngineHtmlV1(
                    SSTORE2.write(bytes(TalismanEngineViewerScript.JS)),
                    SSTORE2.write(bytes(TalismanEngineInspectorScript.JS))
                ),
                new TalismanEngineSvgV1()
            ),
            new TalismanStlRendererV2(mats, gen),
            ITalismanHost(address(TALISMANS)),
            c
        );
    }

    /// @dev Each document is read and reduced to a hash in an external
    ///      self-call, so its memory is freed before the next.
    function test_fork_documentMatchesV3OutsideTheArtwork() public {
        uint256[] memory ids = _sample();
        bytes32[] memory before = new bytes32[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            before[i] = this.documentHash(ids[i]);
        }
        vm.prank(TALISMANS.owner());
        TALISMANS.setRenderer(address(v4));
        uint256 compared;
        for (uint256 i; i < ids.length; ++i) {
            assertEq(this.documentHash(ids[i]), before[i]);
            if (before[i] != bytes32(0)) {
                ++compared;
            }
        }
        assertGt(compared, 20);
    }

    /// @dev The document without its artwork, hashed; zero when the token has none.
    function documentHash(uint256 id) external view returns (bytes32) {
        try TALISMANS.tokenURI(id) returns (string memory uri) {
            return keccak256(bytes(_withoutArtwork(uri)));
        } catch {
            return bytes32(0);
        }
    }

    /// @dev Genesis ids across the range, and up to 24 of the forge's latest.
    function _sample() internal view returns (uint256[] memory ids) {
        uint256 genesis = TALISMANS.genesisMinted();
        uint256 next = TALISMANS.nextTransformId();
        uint256 firstForged = next > 1537 + 24 ? next - 24 : 1537;
        uint256 step = genesis / 24 + 1;
        ids = new uint256[](genesis / step + 1 + (next - firstForged));
        uint256 n;
        for (uint256 id = 1; id <= genesis; id += step) {
            ids[n++] = id;
        }
        for (uint256 id = firstForged; id < next; ++id) {
            ids[n++] = id;
        }
        assembly ("memory-safe") {
            mstore(ids, n)
        }
    }

    function _withoutArtwork(string memory uri) internal pure returns (string memory json) {
        json = string(Base64.decode(LibString.slice(uri, 29)));
        json = _cut(json, '"image":"');
        json = _cut(json, '"animation_url":"');
    }

    function _cut(string memory json, string memory key) internal pure returns (string memory) {
        uint256 at = LibString.indexOf(json, key);
        if (at == LibString.NOT_FOUND) {
            return json;
        }
        uint256 from = at + bytes(key).length;
        return string.concat(LibString.slice(json, 0, from), LibString.slice(json, LibString.indexOf(json, '"', from)));
    }
}
