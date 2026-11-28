// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Base64} from "solady/utils/Base64.sol";
import {LibString} from "solady/utils/LibString.sol";
import {IShackled} from "./IShackled.sol";
import {TalismanEngineV1} from "../engine/TalismanEngineV1.sol";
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
} from "../engine/TalismanEngineTypes.sol";

/// @title ShackledTalisman
/// @notice Renders every Shackled Genesis piece with the Talisman engine.
/// @dev Geometry, colours, lighting and traits come live from the Shackled
///      contract. Every Shackled-specific rule lives here, translated into
///      the engine's general model; {TalismanEngineV1} only draws.
contract ShackledTalisman {
    int256 private constant WAD = 1e18;

    /// @dev Shackled works in integer units about a thousand to the scene;
    ///      the engine in WAD about one to the scene.
    int256 private constant UNIT = 1e15;
    /// @dev Shackled's perspective matrix carries 1 / tan(fov / 2) = 2.145.
    int256 private constant FOV = 4999e16;
    /// @dev Shackled draws a 128 pixel bitmap scaled up to 512; its lines are
    ///      one bitmap pixel wide.
    uint16 private constant WIREFRAME_WIDTH = 40;
    /// @dev Overlapping faces are ordered in pieces of 40 pixels, ten of
    ///      Shackled's bitmap pixels: fine enough that its long crossing
    ///      prisms show no stray piece, coarse enough to stay affordable.
    uint16 private constant PIECE_SIZE = 40;
    /// @dev At most eight rows to a face and eight pieces to an edge. The
    ///      longest faces in the collection would take twelve at 40 pixels,
    ///      but past eight the finer cut changes no visible pixel and costs up
    ///      to a third more gas.
    uint8 private constant MAX_PIECES = 8;

    /// @notice No Shackled Genesis piece has this token id.
    /// @param tokenId The token asked for.
    error TokenDoesNotExist(uint256 tokenId);

    // forge-lint: disable-start(screaming-snake-case-immutable)
    IShackled public immutable shackled;
    TalismanEngineV1 public immutable engine;
    // forge-lint: disable-end(screaming-snake-case-immutable)

    constructor(IShackled shackledContract, TalismanEngineV1 engineContract) {
        shackled = shackledContract;
        engine = engineContract;
    }

    /**
     * @notice The metadata of a Shackled Genesis piece rendered with Talisman, as a base64 `data:application/json` URI.
     * @param tokenId The Shackled Genesis token.
     * @return The metadata URI.
     */
    function tokenURI(uint256 tokenId) external view returns (string memory) {
        return string.concat("data:application/json;base64,", Base64.encode(bytes(tokenJSON(tokenId))));
    }

    /**
     * @notice The metadata document behind {tokenURI}, unencoded: name, description, image, viewer and traits.
     * @param tokenId The Shackled Genesis token.
     * @return The metadata JSON.
     */
    // forge-lint: disable-next-line(mixed-case-function)
    function tokenJSON(uint256 tokenId) public view returns (string memory) {
        (EngineScene memory scene, EngineStyle memory style, IShackled.Metadata memory metadata) = _piece(tokenId);
        return string.concat(
            '{"name":"Shackled Genesis #',
            LibString.toString(tokenId),
            '","description":"Shackled Genesis #',
            LibString.toString(tokenId),
            ', generated on-chain by Shackled and rendered on-chain by Talisman.","image":"data:image/svg+xml;base64,',
            Base64.encode(bytes(engine.renderSvg(scene, style))),
            '","animation_url":"data:text/html;base64,',
            Base64.encode(bytes(engine.renderHtml(scene, style, _viewer()))),
            '","attributes":',
            _attributes(metadata),
            "}"
        );
    }

    /**
     * @notice The image of a Shackled Genesis piece rendered with Talisman, as raw SVG.
     * @param tokenId The Shackled Genesis token.
     * @return The `<svg ...>` document.
     */
    // forge-lint: disable-next-line(mixed-case-function)
    function tokenSVG(uint256 tokenId) external view returns (string memory) {
        (EngineScene memory scene, EngineStyle memory style,) = _piece(tokenId);
        return engine.renderSvg(scene, style);
    }

    /**
     * @notice The interactive viewer of a Shackled Genesis piece rendered with Talisman, as raw HTML. Drag to rotate.
     * @param tokenId The Shackled Genesis token.
     * @return The self-contained HTML document.
     */
    // forge-lint: disable-next-line(mixed-case-function)
    function tokenHTML(uint256 tokenId) external view returns (string memory) {
        (EngineScene memory scene, EngineStyle memory style,) = _piece(tokenId);
        return engine.renderHtml(scene, style, _viewer());
    }

    /**
     * @notice The scene and style a Shackled Genesis piece is drawn with.
     * @param tokenId The Shackled Genesis token.
     * @return scene The mesh, camera, light and shading handed to the engine.
     * @return style How the piece is drawn.
     */
    function sceneOf(uint256 tokenId) external view returns (EngineScene memory scene, EngineStyle memory style) {
        (scene, style,) = _piece(tokenId);
    }

    // --- scene ---------------------------------------------------------------

    function _piece(uint256 tokenId)
        private
        view
        returns (EngineScene memory scene, EngineStyle memory style, IShackled.Metadata memory metadata)
    {
        bytes32 seedHash = shackled.tokenSeedHashes(tokenId);
        if (seedHash == 0) {
            revert TokenDoesNotExist(tokenId);
        }
        IShackled.RenderParams memory params;
        (params, metadata) = shackled.generateGenesisPiece(seedHash);
        scene = _scene(params);
        style = _style(params);
    }

    /// @dev Recentred on the bounding box, since the viewer turns the mesh
    ///      about the origin; the camera moves with it and keeps Shackled's
    ///      line of sight straight down -z. Shackled builds each prism from
    ///      six vertices, its back three first, and leaves out the back
    ///      triangle its fixed view never shows. The viewer turns the piece
    ///      round, so a filled piece gets each back triangle, facing away from
    ///      the camera: the front view still culls it. A wireframe piece
    ///      already draws its edges along the sides.
    function _scene(IShackled.RenderParams memory params) private pure returns (EngineScene memory scene) {
        int256[3][] memory world = _worldVerts(params);
        int256[3] memory center = _boundsCenter(world);

        uint256 nv = world.length;
        scene.mesh.vertices = new int256[3][](nv);
        scene.mesh.colors = new uint32[](nv);
        scene.mesh.colorMode = ColorMode.PerVertex;
        for (uint256 i; i < nv; ++i) {
            for (uint256 k; k < 3; ++k) {
                scene.mesh.vertices[i][k] = (world[i][k] - center[k]) * UNIT;
            }
            scene.mesh.colors[i] = _rgb(params.cols[i]);
        }
        uint256 shackledFaces = params.faces.length;
        uint256 backs = params.wireframe ? 0 : nv / 6;
        uint256 nf = shackledFaces + backs;
        scene.mesh.faces = new uint256[3][](nf);
        for (uint256 i; i < shackledFaces; ++i) {
            scene.mesh.faces[i] = params.faces[i];
        }
        for (uint256 p; p < backs; ++p) {
            uint256 b = p * 6;
            scene.mesh.faces[shackledFaces + p] = [b, b + 2, b + 1];
        }
        scene.mesh.normals = new int256[3][](nf);
        scene.mesh.normalMode = NormalMode.PerFace;
        for (uint256 i; i < nf; ++i) {
            scene.mesh.normals[i] = _shackledNormal(world, scene.mesh.faces[i]);
        }

        int256[3] memory eye = [-center[0] * UNIT, -center[1] * UNIT, -center[2] * UNIT];
        scene.camera = EngineCamera({
            eye: eye,
            target: [eye[0], eye[1], eye[2] - WAD],
            up: [int256(0), WAD, 0],
            projection: Projection.Perspective,
            fov: FOV,
            extent: WAD,
            near: UNIT
        });

        IShackled.LightingParams memory lp = params.lightingParams;
        // Shackled's light position is the direction toward the light.
        scene.light = EngineLight({
            kind: LightKind.Directional,
            vector: [-lp.lightPos[0] * WAD, -lp.lightPos[1] * WAD, -lp.lightPos[2] * WAD],
            falloffDistance: 0,
            falloffMax: WAD
        });
        if (lp.lightPos[0] == 0 && lp.lightPos[1] == 0 && lp.lightPos[2] == 0) {
            scene.light.vector = [int256(0), 0, -WAD];
        }
        scene.shading = _shading(lp);
    }

    /// @dev Shackled adds its light onto the vertex colour: an ambient term, a
    ///      diffuse term on |N.L| and a Blinn-Phong highlight, the last two
    ///      divided by the light's squared distance as a falloff. The diffuse
    ///      division is in integers, so a diffuse power below the falloff
    ///      adds nothing, as in every genesis piece; it is carried over the
    ///      same way, on the same normal as the highlight.
    function _shading(IShackled.LightingParams memory lp) private pure returns (EngineShading memory sh) {
        sh.sidedness = Sidedness.Absolute;
        sh.emission = WAD;
        sh.lightColor = _rgb(lp.lightColDiff);
        sh.highlightColor = _rgb(lp.lightColSpec);
        sh.shininess = lp.inverseShininess > 255 ? 255 : uint8(lp.inverseShininess);
        sh.rimPower = 1;
        if (!lp.applyLighting) {
            return sh;
        }
        int256 falloff =
            lp.lightPos[0] * lp.lightPos[0] + lp.lightPos[1] * lp.lightPos[1] + lp.lightPos[2] * lp.lightPos[2];
        if (falloff == 0) {
            falloff = 1;
        }
        sh.ambientLight = lp.lightAmbiPower * WAD;
        sh.diffuseLight = (lp.lightDiffPower / falloff) * WAD;
        sh.specular = (lp.lightSpecPower * WAD) / falloff;
    }

    function _style(IShackled.RenderParams memory params) private pure returns (EngineStyle memory) {
        CullFace cull = params.backfaceCulling ? CullFace.Back : CullFace.None;
        return EngineStyle({
            size: 512,
            background: Background({
                kind: BackgroundKind.VerticalGradient,
                top: _rgb(params.backgroundColor[0]),
                bottom: _rgb(params.backgroundColor[1])
            }),
            cull: cull,
            gouraud: true,
            seams: !params.wireframe,
            wireframe: params.wireframe,
            strokeWidth: params.wireframe ? WIREFRAME_WIDTH : 10,
            // Shackled resolves overlaps per pixel; its long prisms cross.
            pieceSize: PIECE_SIZE,
            maxPieces: MAX_PIECES,
            invert: params.invert
        });
    }

    /// @dev Shackled's pieces hold still until dragged. Otherwise as the
    ///      Talisman viewer: the canvas keeps its drawing buffer so a still can
    ///      be captured from outside the viewer's frame, and the spin settings
    ///      match, should the spin be turned on.
    function _viewer() private pure returns (ViewerOptions memory) {
        return ViewerOptions({
            orbit: true,
            autoRotate: false,
            spinSpeed: 300,
            spinStallMs: 100,
            spinEaseMs: 800,
            depthTest: true,
            preserveDrawingBuffer: true,
            inspector: false
        });
    }

    /// @dev The normal Shackled lights a face by. It takes the face's normal
    ///      reversed, into the surface, and its normalising step returns the
    ///      x and z components swapped. The highlight's half vector passes
    ///      through that step twice and comes out whole; the normal passes
    ///      once and stays swapped, which is what places Shackled's highlights.
    function _shackledNormal(int256[3][] memory world, uint256[3] memory face) private pure returns (int256[3] memory) {
        int256[3] memory a = world[face[0]];
        int256[3] memory b = world[face[1]];
        int256[3] memory c = world[face[2]];
        int256[3] memory e1 = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
        int256[3] memory e2 = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
        int256 nx = e1[1] * e2[2] - e1[2] * e2[1];
        int256 ny = e1[2] * e2[0] - e1[0] * e2[2];
        int256 nz = e1[0] * e2[1] - e1[1] * e2[0];
        return [-nz, -ny, -nx];
    }

    function _worldVerts(IShackled.RenderParams memory params) private pure returns (int256[3][] memory world) {
        uint256 n = params.verts.length;
        world = new int256[3][](n);
        for (uint256 i; i < n; ++i) {
            for (uint256 k; k < 3; ++k) {
                world[i][k] = params.verts[i][k] * params.objScale + params.objPosition[k];
            }
        }
    }

    function _boundsCenter(int256[3][] memory world) private pure returns (int256[3] memory center) {
        if (world.length == 0) {
            return center;
        }
        // Copied by value: assigning `world[0]` would alias it, and the bounds
        // would write through into the vertex.
        int256[3] memory lo = [world[0][0], world[0][1], world[0][2]];
        int256[3] memory hi = [world[0][0], world[0][1], world[0][2]];
        for (uint256 i = 1; i < world.length; ++i) {
            for (uint256 k; k < 3; ++k) {
                if (world[i][k] < lo[k]) {
                    lo[k] = world[i][k];
                }
                if (world[i][k] > hi[k]) {
                    hi[k] = world[i][k];
                }
            }
        }
        for (uint256 k; k < 3; ++k) {
            center[k] = (lo[k] + hi[k]) / 2;
        }
    }

    function _rgb(int256[3] memory c) private pure returns (uint32) {
        uint256 rgb;
        for (uint256 k; k < 3; ++k) {
            int256 v = c[k] < 0 ? int256(0) : (c[k] > 255 ? int256(255) : c[k]);
            // forge-lint: disable-next-line(unsafe-typecast)
            rgb = (rgb << 8) | uint256(v);
        }
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint32(rgb);
    }

    // --- traits --------------------------------------------------------------

    /// @dev Shackled's own trait names and values, as a standard attributes array.
    function _attributes(IShackled.Metadata memory m) private pure returns (string memory) {
        return string.concat(
            "[",
            _trait("Structure", m.geomSpec),
            ",",
            _trait("Chroma", m.colorScheme),
            ",",
            _trait("Pseudosymmetry", m.pseudoSymmetry),
            ",",
            _trait("Wireframe", m.wireframe),
            ",",
            _trait("Inversion", m.inversion),
            ",",
            _trait("Prisms", LibString.toString(m.nPrisms)),
            "]"
        );
    }

    function _trait(string memory key, string memory value) private pure returns (string memory) {
        return string.concat('{"trait_type":"', key, '","value":"', LibString.escapeJSON(value), '"}');
    }
}
