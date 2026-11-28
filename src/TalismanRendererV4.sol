// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {ITalismanHost} from "./ITalismanHost.sol";
import {ITalismanRenderer} from "./ITalismanRenderer.sol";
import {TalismanCore} from "./TalismanCore.sol";
import {TalismanForms} from "./TalismanForms.sol";
import {TalismanGeneratorV2} from "./TalismanGeneratorV2.sol";
import {TalismanLitMaterials} from "./TalismanLitMaterials.sol";
import {TalismanMaterials} from "./TalismanMaterials.sol";
import {TalismanStlRendererV2} from "./TalismanStlRendererV2.sol";
import {Triangle} from "./TalismanStructs.sol";
import {TalismanTransformationLib} from "./TalismanTransformationLib.sol";
import {TalismanEngineV1} from "./engine/TalismanEngineV1.sol";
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
} from "./engine/TalismanEngineTypes.sol";

/// @title TalismanRendererV4
/// @notice Renders each talisman's image, viewer and model with the Talisman engine.
/// @dev Every Talisman-specific choice lives here: the generator's mesh and
///      palette, the camera pose, the light carried in from the camera, and
///      each material's lit profile. {TalismanEngineV1} only draws what it is
///      handed.
contract TalismanRendererV4 is ITalismanRenderer {
    int256 private constant WAD = 1e18;

    /// @dev The camera pose of every earlier renderer: yaw 45 degrees, pitch
    ///      about 13.3 degrees, 4.23 bounding radii out, a 35 degree view.
    int256 private constant CAM_DIST_PER_MILLE = 4230;
    int256 private constant CAM_Y_PER_MILLE = 970;
    int256 private constant CAM_XZ_PER_MILLE = 2910;
    int256 private constant FOV = 35e18;

    /// @dev The light sits between the camera and the talisman, at this
    ///      fraction of the camera's distance, and brightens toward it: its
    ///      falloff is one at the talisman's centre, capped at `FALLOFF_MAX`.
    int256 private constant LIGHT_PULL = 62e16;
    int256 private constant FALLOFF_MAX = 125e16;

    uint256 private constant MAX_URL_COMPONENT_BYTES = 128;
    uint256 private constant MAX_DESCRIPTION_BYTES = 512;

    /// @notice What the owner of the token contract can change about the metadata document.
    /// @dev RendererV3's fields in RendererV3's order, then V4's own, so a
    ///      RendererV3 config carries over field for field.
    struct MetadataConfig {
        bool externalUrlEnabled;
        string urlPrefix;
        string urlSuffix;
        /// @dev 0 never expires.
        uint64 urlExpiresAt;
        bool backgroundColorEnabled;
        /// @dev Six lowercase hex characters, no `#`.
        bytes3 backgroundColor;
        bool descriptionEnabled;
        /// @dev Printable ASCII only.
        string description;
        bool chromaTrait;
        bool seedTrait;
        bool genesisTrait;
        bool coreKindTrait;
        bool coreSeedTrait;
        bool seamStroke;
        /// @dev Changes no pixel; lets a still be captured from the canvas.
        bool preserveDrawingBuffer;
        /// @dev Off lights each face without the material's wrap, highlight
        ///      and rim.
        bool perVertexLighting;
        /// @dev Whether the viewer's auto-rotate holds still for `spinStallMs`
        ///      after load and then eases up to speed over `spinEaseMs`.
        bool spinEase;
        uint16 spinStallMs;
        uint16 spinEaseMs;
        /// @dev Whether the viewer carries the engine's inspector.
        bool inspector;
        /// @dev Whether each face blends its lit corners across it (Gouraud
        ///      shading). Off fills each face with the mean of its corners.
        bool gouraud;
        /// @dev Whether a drag turns the talisman in the viewer. Off leaves
        ///      the auto-rotate as the only motion.
        bool orbit;
    }

    struct CoreFacet {
        string key;
        string value;
        /// @dev True for a `<Pole> Kind` facet, false for a `<Pole> Core N` facet.
        bool kind;
    }

    /// @notice Only the owner of the token contract may change the metadata config.
    error NotHostOwner();
    /// @notice The metadata config is frozen and can no longer change.
    error ConfigIsFrozen();
    /// @notice A URL part is too long, or holds a character a URL in the metadata cannot carry.
    error InvalidUrlComponent();
    /// @notice The external link was switched on without a URL.
    error ExternalUrlEnabledWithoutPrefix();
    /// @notice The description is too long, or holds a character the metadata cannot carry.
    error InvalidDescription();
    /// @notice The description was switched on without any text.
    error DescriptionEnabledWithoutText();

    event MetadataConfigUpdated(MetadataConfig newConfig);
    event MetadataConfigFrozen();

    // forge-lint: disable-start(screaming-snake-case-immutable)
    TalismanMaterials public immutable materials;
    TalismanGeneratorV2 public immutable generator;
    TalismanEngineV1 public immutable engine;
    TalismanStlRendererV2 public immutable stlRenderer;
    /// @notice The token contract, whose owner sets the metadata config.
    ITalismanHost public immutable host;
    // forge-lint: disable-end(screaming-snake-case-immutable)

    /// @notice Whether the metadata config is frozen for good.
    bool public configFrozen;

    MetadataConfig private _config;

    constructor(
        TalismanMaterials materialsContract,
        TalismanGeneratorV2 generatorContract,
        TalismanEngineV1 engineContract,
        TalismanStlRendererV2 stlRendererContract,
        ITalismanHost hostContract,
        MetadataConfig memory initialConfig
    ) {
        materials = materialsContract;
        generator = generatorContract;
        engine = engineContract;
        stlRenderer = stlRendererContract;
        host = hostContract;
        _validateConfig(initialConfig);
        _config = initialConfig;
    }

    // --- configuration -------------------------------------------------------

    /**
     * @notice The current metadata config.
     * @return The config every token's metadata is written with.
     */
    function config() external view returns (MetadataConfig memory) {
        return _config;
    }

    /**
     * @notice Changes the metadata config. May only be called by the owner of the token contract, until the config
     *         is frozen.
     * @param newConfig The new config.
     * @dev Follow with the token contract's `setRenderer` to emit ERC-4906 `BatchMetadataUpdate`.
     */
    function setMetadataConfig(MetadataConfig calldata newConfig) external {
        if (configFrozen) {
            revert ConfigIsFrozen();
        }
        _requireHostOwner();
        _validateConfig(newConfig);
        _config = newConfig;
        emit MetadataConfigUpdated(newConfig);
    }

    /**
     * @notice Freezes the metadata config for good. May only be called by the owner of the token contract.
     * @dev Freezes the `external_url` expiry too.
     */
    function freezeConfig() external {
        if (configFrozen) {
            revert ConfigIsFrozen();
        }
        _requireHostOwner();
        configFrozen = true;
        emit MetadataConfigFrozen();
    }

    // --- ITalismanRenderer ---------------------------------------------------

    /// @inheritdoc ITalismanRenderer
    function unrevealedURI(uint256 tokenId) external view override returns (string memory) {
        string memory json = string.concat(
            '{"name":"Talisman #',
            LibString.toString(tokenId),
            '"',
            _descriptionField(),
            ',"image":"data:image/svg+xml;base64,',
            Base64.encode(bytes(_unrevealedSvg())),
            '"',
            _externalUrlField(tokenId),
            _backgroundColorField(),
            "}"
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @inheritdoc ITalismanRenderer
    function tokenURIFromTraits(
        uint256 tokenId,
        uint8 materialId,
        TalismanForms.ShapeForm form,
        uint8 cores,
        uint16 seed,
        bool genesis
    ) external view override returns (string memory) {
        TalismanGeneratorV2.Talisman memory tal = _generate(materialId, form, cores, seed);
        EngineScene memory scene = _scene(tal);
        EngineStyle memory style = _style();
        string memory json = string.concat(
            '{"name":"Talisman #',
            LibString.toString(tokenId),
            '"',
            _descriptionField(),
            ',"image":"data:image/svg+xml;base64,',
            Base64.encode(bytes(engine.renderSvg(scene, style))),
            '","animation_url":"data:text/html;base64,',
            Base64.encode(bytes(engine.renderHtml(scene, style, _viewer()))),
            '"',
            _externalUrlField(tokenId),
            _backgroundColorField(),
            ',"attributes":',
            _attributes(tokenId, tal, genesis, seed),
            "}"
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @inheritdoc ITalismanRenderer
    /// @dev Returns the raw SVG.
    function imageFromTraits(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        external
        view
        override
        returns (string memory)
    {
        return engine.renderSvg(_scene(_generate(materialId, form, cores, seed)), _style());
    }

    /// @inheritdoc ITalismanRenderer
    /// @dev Returns the raw HTML.
    function htmlFromTraits(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        external
        view
        override
        returns (string memory)
    {
        return engine.renderHtml(_scene(_generate(materialId, form, cores, seed)), _style(), _viewer());
    }

    /// @inheritdoc ITalismanRenderer
    /// @dev Returns the raw STL.
    function stlFromTraits(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        external
        view
        override
        returns (bytes memory)
    {
        return stlRenderer.stlFromTraits(materialId, form, cores, seed);
    }

    /**
     * @notice The scene a talisman is drawn from: its mesh, camera, light and surface.
     * @param materialId The talisman's material.
     * @param form The talisman's form.
     * @param cores The talisman's core count.
     * @param seed The talisman's seed.
     * @return The scene handed to the engine.
     */
    function sceneFromTraits(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        external
        view
        returns (EngineScene memory)
    {
        return _scene(_generate(materialId, form, cores, seed));
    }

    /**
     * @notice The core traits of a talisman: per filled pole, a `<Pole> Kind` naming the kind it holds, then one
     *         `<Pole> Core I` to `IV` per core with that core's seed. Lithic first.
     * @param tokenId The talisman.
     * @param materialId The talisman's material.
     * @param form The talisman's form.
     * @param coreCount The talisman's core count.
     * @return The core traits, whatever the metadata config switches on.
     * @dev Empty when the stored cores cannot be read or do not reproduce the traits.
     */
    function coreFacetsOf(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        external
        view
        returns (CoreFacet[] memory)
    {
        return _coreFacets(tokenId, materialId, form, coreCount);
    }

    /**
     * @notice The `"<Material> <Form>"` kinds a talisman can merge under. A Mythic has one per pole, Lithic first.
     * @param tokenId The talisman.
     * @param materialId The talisman's material.
     * @param form The talisman's form.
     * @param coreCount The talisman's core count.
     * @return The kinds.
     * @dev Falls back to the passed traits when the stored cores do not reproduce them; empty when a Mythic's
     *      poles cannot be recovered.
     */
    function mergeKindsOf(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        external
        view
        returns (string[] memory)
    {
        return _mergeKinds(tokenId, materialId, form, coreCount);
    }

    // --- scene ---------------------------------------------------------------

    function _generate(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        private
        view
        returns (TalismanGeneratorV2.Talisman memory)
    {
        TalismanMaterials.Material memory mat = materials.getMaterial(materialId);
        TalismanGeneratorV2.FacetTier tier = generator.tierFromCores(cores, mat.essence);
        return generator.generate(mat, materialId, form, cores, tier, seed);
    }

    /// @dev The generator's triangles share no vertices, so each face gets
    ///      three of its own and keeps its facet colour.
    function _scene(TalismanGeneratorV2.Talisman memory tal) private view returns (EngineScene memory scene) {
        Triangle[] memory tris = tal.triangles;
        uint256 n = tris.length;
        scene.mesh = EngineMesh({
            vertices: new int256[3][](n * 3),
            faces: new uint256[3][](n),
            colors: new uint32[](n),
            colorMode: ColorMode.PerFace,
            normals: new int256[3][](0),
            normalMode: NormalMode.Geometric
        });
        for (uint256 i; i < n; ++i) {
            Triangle memory t = tris[i];
            uint256 v = i * 3;
            scene.mesh.vertices[v] = [t.p1.x, t.p1.y, t.p1.z];
            scene.mesh.vertices[v + 1] = [t.p2.x, t.p2.y, t.p2.z];
            scene.mesh.vertices[v + 2] = [t.p3.x, t.p3.y, t.p3.z];
            scene.mesh.faces[i] = [v, v + 1, v + 2];
            scene.mesh.colors[i] = t.materialId < tal.materials.length ? tal.materials[t.materialId].color : 0xFFFFFF;
        }

        int256 distance = (tal.maxRadius * CAM_DIST_PER_MILLE) / 1000;
        int256 xz = (distance * CAM_XZ_PER_MILLE) / CAM_DIST_PER_MILLE;
        int256[3] memory eye = [xz, (distance * CAM_Y_PER_MILLE) / CAM_DIST_PER_MILLE, xz];
        scene.camera = EngineCamera({
            eye: eye,
            target: [int256(0), 0, 0],
            up: [int256(0), WAD, 0],
            projection: Projection.Perspective,
            fov: FOV,
            extent: WAD,
            near: distance / 100
        });

        int256[3] memory lightPos =
            [(eye[0] * LIGHT_PULL) / WAD, (eye[1] * LIGHT_PULL) / WAD, (eye[2] * LIGHT_PULL) / WAD];
        scene.light = EngineLight({
            kind: LightKind.Point,
            vector: lightPos,
            falloffDistance: (distance * LIGHT_PULL) / WAD,
            falloffMax: FALLOFF_MAX
        });

        scene.shading = _shading(tal.material, TalismanLitMaterials.params(tal.materialId), _config.perVertexLighting);
    }

    /// @dev A material's own response (`reflectance`, `ambient`, `emissive`)
    ///      carries the base brightness; its lit profile adds the wrap, the
    ///      glow and the highlight, a white sheen pulled toward the facet
    ///      colour by the profile's tint. Without `profile` the glow stays and
    ///      the wrap, highlight and rim drop out.
    function _shading(TalismanMaterials.Material memory mat, TalismanLitMaterials.LitParams memory lit, bool profile)
        private
        pure
        returns (EngineShading memory)
    {
        return EngineShading({
            sidedness: Sidedness.TwoSided,
            emission: lit.glow + mat.emissive + (mat.reflectance * mat.ambient) / WAD,
            diffuse: (mat.reflectance * (WAD - mat.ambient)) / WAD,
            wrap: profile ? lit.wrap : int256(0),
            lightColor: 0xFFFFFF,
            ambientLight: 0,
            diffuseLight: 0,
            specular: profile ? (lit.specularGain * mat.reflectance) / WAD : int256(0),
            // forge-lint: disable-next-line(unsafe-typecast)
            shininess: uint8(lit.shininess),
            rim: profile ? lit.rimGain : int256(0),
            // forge-lint: disable-next-line(unsafe-typecast)
            rimPower: uint8(lit.rimPower),
            highlightColor: 0xFFFFFF,
            highlightTint: lit.tint,
            highlightOver: true
        });
    }

    function _style() private view returns (EngineStyle memory) {
        return EngineStyle({
            size: 512,
            background: Background({kind: BackgroundKind.Solid, top: 0x000000, bottom: 0x000000}),
            cull: CullFace.Back,
            gouraud: _config.gouraud,
            seams: _config.seamStroke,
            wireframe: false,
            strokeWidth: 10,
            // A talisman is convex with its back faces culled: no face ever
            // overlaps another, so whole faces order exactly.
            pieceSize: 0,
            maxPieces: 0,
            invert: false
        });
    }

    function _viewer() private view returns (ViewerOptions memory) {
        MetadataConfig storage cfg = _config;
        return ViewerOptions({
            orbit: cfg.orbit,
            autoRotate: true,
            spinSpeed: 300,
            spinStallMs: cfg.spinEase ? cfg.spinStallMs : 0,
            spinEaseMs: cfg.spinEase ? cfg.spinEaseMs : 0,
            depthTest: true,
            preserveDrawingBuffer: cfg.preserveDrawingBuffer,
            inspector: cfg.inspector
        });
    }

    function _requireHostOwner() private view {
        if (msg.sender != host.owner()) {
            revert NotHostOwner();
        }
    }

    /// @dev Rejected on write rather than escaped on every read: one bad byte
    ///      would break every token's metadata.
    function _validateConfig(MetadataConfig memory cfg) private pure {
        if (
            !_isEmittable(bytes(cfg.urlPrefix), MAX_URL_COMPONENT_BYTES, false)
                || !_isEmittable(bytes(cfg.urlSuffix), MAX_URL_COMPONENT_BYTES, false)
        ) {
            revert InvalidUrlComponent();
        }
        if (cfg.externalUrlEnabled && bytes(cfg.urlPrefix).length == 0) {
            revert ExternalUrlEnabledWithoutPrefix();
        }
        if (!_isEmittable(bytes(cfg.description), MAX_DESCRIPTION_BYTES, true)) {
            revert InvalidDescription();
        }
        if (cfg.descriptionEnabled && bytes(cfg.description).length == 0) {
            revert DescriptionEnabledWithoutText();
        }
    }

    /// @dev Printable ASCII, no quote or backslash; URLs also refuse the space.
    function _isEmittable(bytes memory value, uint256 maxLen, bool allowSpace) private pure returns (bool) {
        if (value.length > maxLen) {
            return false;
        }
        uint8 low = allowSpace ? 0x20 : 0x21;
        for (uint256 i; i < value.length; ++i) {
            uint8 ch = uint8(value[i]);
            if (ch < low || ch > 0x7E || ch == 0x22 || ch == 0x5C) {
                return false;
            }
        }
        return true;
    }

    // --- metadata ------------------------------------------------------------

    function _descriptionField() private view returns (string memory) {
        if (!_config.descriptionEnabled) {
            return "";
        }
        return string.concat(',"description":"', _config.description, '"');
    }

    function _externalUrlField(uint256 tokenId) private view returns (string memory) {
        MetadataConfig storage cfg = _config;
        if (!cfg.externalUrlEnabled) {
            return "";
        }
        if (cfg.urlExpiresAt != 0 && block.timestamp >= cfg.urlExpiresAt) {
            return "";
        }
        return string.concat(',"external_url":"', cfg.urlPrefix, LibString.toString(tokenId), cfg.urlSuffix, '"');
    }

    function _backgroundColorField() private view returns (string memory) {
        MetadataConfig storage cfg = _config;
        if (!cfg.backgroundColorEnabled) {
            return "";
        }
        return string.concat(
            ',"background_color":"', LibString.toHexStringNoPrefix(uint256(uint24(cfg.backgroundColor)), 3), '"'
        );
    }

    /// @dev `Material` is unconditional and first, so every later entry prepends
    ///      its own separator.
    function _attributes(uint256 tokenId, TalismanGeneratorV2.Talisman memory tal, bool genesis, uint16 seed)
        private
        view
        returns (string memory)
    {
        MetadataConfig storage cfg = _config;

        string memory buf = string.concat("[", _strTrait("Material", tal.material.name));

        if (cfg.chromaTrait) {
            buf = string.concat(
                buf, ",", _strTrait("Chroma", materials.chromaName(TalismanMaterials.Chroma(tal.chroma)))
            );
        }

        buf = string.concat(
            buf,
            ",",
            _strTrait("Essence", materials.essenceName(tal.material.essence)),
            ",",
            _strTrait("Form", _formName(TalismanForms.ShapeForm(tal.shapeForm))),
            ",",
            _strTrait("Tier", generator.facetTierName(TalismanGeneratorV2.FacetTier(tal.facetTier))),
            ",",
            _strTrait("Cores", _coresValue(tal.cores, tal.material.essence))
        );

        if (cfg.seedTrait) {
            buf = string.concat(buf, ",", _strTrait("Seed", LibString.toHexString(uint256(seed), 2)));
        }
        if (cfg.genesisTrait) {
            buf = string.concat(buf, ",", _trait("Genesis", genesis ? "true" : "false"));
        }
        if (cfg.coreKindTrait || cfg.coreSeedTrait) {
            buf = string.concat(
                buf, _coreFacetEntries(tokenId, tal.materialId, TalismanForms.ShapeForm(tal.shapeForm), tal.cores)
            );
        }

        return string.concat(buf, "]");
    }

    /// @dev A 2+2 Mythic and a four-core Prime both hold four; `"2 + 2"` keeps
    ///      them distinct values. An odd Mythic count is unreachable and falls
    ///      back to the plain count.
    function _coresValue(uint8 cores, TalismanMaterials.Essence essence) private pure returns (string memory) {
        if (essence == TalismanMaterials.Essence.Mythic && cores >= 2 && cores % 2 == 0) {
            string memory perPole = LibString.toString(uint256(cores) / 2);
            return string.concat(perPole, " + ", perPole);
        }
        return LibString.toString(uint256(cores));
    }

    /// @dev An external self-call, so a revert inside costs the token its core
    ///      facets rather than its whole document.
    function _coreFacetEntries(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        private
        view
        returns (string memory buf)
    {
        MetadataConfig storage cfg = _config;
        try this.coreFacetsOf(tokenId, materialId, form, coreCount) returns (CoreFacet[] memory facets) {
            for (uint256 i; i < facets.length; ++i) {
                if (facets[i].kind ? cfg.coreKindTrait : cfg.coreSeedTrait) {
                    buf = string.concat(buf, ",", _strTrait(facets[i].key, facets[i].value));
                }
            }
        } catch {}
    }

    /// @dev Only the stored cores can describe a Mythic's two poles; its derived
    ///      material id folds them together.
    function _coreFacets(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        private
        view
        returns (CoreFacet[] memory)
    {
        uint256[] memory cores = _storedCores(tokenId, materialId, form, coreCount);
        if (cores.length == 0) {
            return new CoreFacet[](0);
        }
        (uint256[] memory lithic, uint256[] memory lumic) = _splitByPole(cores);

        uint256 total;
        if (lithic.length != 0) {
            total += 1 + lithic.length;
        }
        if (lumic.length != 0) {
            total += 1 + lumic.length;
        }

        CoreFacet[] memory out = new CoreFacet[](total);
        uint256 written = _writePole(out, 0, "Lithic", lithic);
        _writePole(out, written, "Lumic", lumic);
        return out;
    }

    /// @dev Empty unless the token contract's stored cores reproduce the traits
    ///      passed in: a preview of a transformation is described by its traits
    ///      alone.
    function _storedCores(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        private
        view
        returns (uint256[] memory)
    {
        try host.coresOf(tokenId) returns (uint256[] memory cores) {
            if (
                cores.length != 0 && cores.length == coreCount
                    && TalismanTransformationLib.deriveMaterialId(materials, cores) == materialId
                    && TalismanTransformationLib.deriveShapeForm(cores) == form
            ) {
                return cores;
            }
        } catch {}
        return new uint256[](0);
    }

    /// @dev An empty pole is absent rather than named "None", which would become
    ///      a filterable value.
    function _writePole(CoreFacet[] memory out, uint256 at, string memory pole, uint256[] memory group)
        private
        view
        returns (uint256)
    {
        if (group.length == 0) {
            return at;
        }

        out[at++] = CoreFacet({key: string.concat(pole, " Kind"), value: _kindOf(group), kind: true});

        string memory coreKey = string.concat(pole, " Core");

        // The seed alone; material and form would only restate the kind facet.
        for (uint256 i; i < group.length; ++i) {
            out[at++] = CoreFacet({
                key: string.concat(coreKey, " ", _ordinal(i)),
                value: LibString.toHexString(uint256(TalismanCore.seed(group[i])), 2),
                kind: false
            });
        }

        return at;
    }

    /// @dev A pole never holds more than four cores; the fallback is unreachable.
    function _ordinal(uint256 index) private pure returns (string memory) {
        if (index == 0) {
            return "I";
        }
        if (index == 1) {
            return "II";
        }
        if (index == 2) {
            return "III";
        }
        if (index == 3) {
            return "IV";
        }
        return LibString.toString(index + 1);
    }

    /// @dev Unlike {_coreFacets}, falls back to the passed traits: a merge key
    ///      is determined by those alone.
    function _mergeKinds(uint256 tokenId, uint8 materialId, TalismanForms.ShapeForm form, uint8 coreCount)
        private
        view
        returns (string[] memory)
    {
        uint256[] memory cores = _storedCores(tokenId, materialId, form, coreCount);
        if (cores.length == 0) {
            return _fallbackKinds(materialId, form);
        }
        (uint256[] memory lithic, uint256[] memory lumic) = _splitByPole(cores);
        uint256 lithicCount = lithic.length;
        uint256 lumicCount = lumic.length;

        string memory lithicKind = lithicCount == 0 ? "" : _kindOf(lithic);
        string memory lumicKind = lumicCount == 0 ? "" : _kindOf(lumic);

        if (lithicCount == 0 && lumicCount == 0) {
            return new string[](0);
        }
        if (lithicCount == 0) {
            return _one(lumicKind);
        }
        if (lumicCount == 0 || keccak256(bytes(lithicKind)) == keccak256(bytes(lumicKind))) {
            return _one(lithicKind);
        }

        string[] memory both = new string[](2);
        both[0] = lithicKind;
        both[1] = lumicKind;
        return both;
    }

    /// @dev A Mythic's poles are unrecoverable from the derived pair, so it gets
    ///      no entry rather than a placeholder kind.
    function _fallbackKinds(uint8 materialId, TalismanForms.ShapeForm form) private view returns (string[] memory) {
        TalismanMaterials.Material memory mat = materials.getMaterial(materialId);
        if (mat.essence == TalismanMaterials.Essence.Mythic) {
            return new string[](0);
        }
        return _one(string.concat(mat.name, " ", _formName(form)));
    }

    /// @dev Uses the merge rule's own helpers, so the trait can never name a kind
    ///      that would not merge.
    function _kindOf(uint256[] memory cores) private view returns (string memory) {
        uint8 mid = TalismanTransformationLib.deriveMaterialId(materials, cores);
        TalismanForms.ShapeForm form = TalismanTransformationLib.deriveShapeForm(cores);
        return string.concat(materials.getMaterial(mid).name, " ", _formName(form));
    }

    /// @dev The split cleaving performs. A core of Mythic essence is dropped;
    ///      that state is unreachable.
    function _splitByPole(uint256[] memory cores)
        private
        view
        returns (uint256[] memory lithic, uint256[] memory lumic)
    {
        uint256 len = cores.length;
        uint256 lithicCount;
        uint256 lumicCount;
        for (uint256 i; i < len; ++i) {
            TalismanMaterials.Essence essence = _coreEssence(cores[i]);
            if (essence == TalismanMaterials.Essence.Lithic) {
                ++lithicCount;
            } else if (essence == TalismanMaterials.Essence.Lumic) {
                ++lumicCount;
            }
        }

        lithic = new uint256[](lithicCount);
        lumic = new uint256[](lumicCount);
        uint256 li;
        uint256 ui;
        for (uint256 i; i < len; ++i) {
            TalismanMaterials.Essence essence = _coreEssence(cores[i]);
            if (essence == TalismanMaterials.Essence.Lithic) {
                lithic[li++] = cores[i];
            } else if (essence == TalismanMaterials.Essence.Lumic) {
                lumic[ui++] = cores[i];
            }
        }
    }

    function _coreEssence(uint256 core) private view returns (TalismanMaterials.Essence essence) {
        (essence,) = materials.elementOf(TalismanCore.materialId(core));
    }

    function _one(string memory value) private pure returns (string[] memory out) {
        out = new string[](1);
        out[0] = value;
    }

    /// @dev `Rock` reads as `Boulder`, so a Rock-material Rock-form talisman is
    ///      not a "Rock Rock".
    function _formName(TalismanForms.ShapeForm form) private pure returns (string memory) {
        if (form == TalismanForms.ShapeForm.Rock) {
            return "Boulder";
        }
        return TalismanForms.shapeFormName(form);
    }

    function _trait(string memory key, string memory rawValue) private pure returns (string memory) {
        return string.concat('{"trait_type":"', key, '","value":', rawValue, "}");
    }

    function _strTrait(string memory key, string memory value) private pure returns (string memory) {
        return _trait(key, string.concat('"', value, '"'));
    }

    function _unrevealedSvg() private pure returns (string memory) {
        return string.concat(
            "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 512 512'>",
            "<rect width='100%' height='100%' fill='#000'/>",
            "<svg viewBox='-8 -8 302 366' x='128' y='128' width='256' height='256' preserveAspectRatio='xMidYMid meet'>",
            "<path d='M 3 62 L 63 222 L 138 350 L 213 222 L 283 62 L 183 2 L 93 2 M 183 2 L 143 52 L 3 62 L 93 2 L 143 52 L 63 222 L 213 222 L 143 52 L 283 62'",
            " fill='none' stroke='#ffffff' stroke-width='6' stroke-linecap='round' stroke-linejoin='round'>",
            "<animate attributeName='stroke' values='#ffffff;#9aa0a6;#ffffff' dur='2.4s' repeatCount='indefinite'/>",
            "</path>",
            "</svg>",
            "</svg>"
        );
    }
}
