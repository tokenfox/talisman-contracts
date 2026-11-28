// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {DynamicBufferLib} from "solady/utils/DynamicBufferLib.sol";
import {LibString} from "solady/utils/LibString.sol";
import {SSTORE2} from "solady/utils/SSTORE2.sol";
import {TalismanEngineMath as M} from "./TalismanEngineMath.sol";
import {
    Background,
    BackgroundKind,
    ColorMode,
    EngineCamera,
    EngineLight,
    EngineMesh,
    EngineScene,
    EngineShading,
    EngineStyle,
    LightKind,
    NormalMode,
    Projection,
    ViewerOptions
} from "./TalismanEngineTypes.sol";

/// @title TalismanEngineHtmlV1
/// @notice Writes the interactive HTML viewer for {TalismanEngineV1}.
/// @dev Holds no drawing logic of its own: the page carries the scene as
///      data, and the viewer script lights and projects it the way the
///      engine does. Separate from the engine only to keep each contract
///      under the size limit; call it through {TalismanEngineV1.renderHtml},
///      which validates the scene first.
contract TalismanEngineHtmlV1 {
    using DynamicBufferLib for DynamicBufferLib.DynamicBuffer;

    /// @notice The viewer script pointer given at deployment holds no script.
    error InvalidViewerScript();

    /// @notice The inspector script pointer given at deployment holds no script.
    error InvalidInspectorScript();

    // forge-lint: disable-start(screaming-snake-case-immutable)
    /// @notice The SSTORE2 pointer holding the viewer's script.
    address public immutable viewerScript;

    /// @notice The SSTORE2 pointer holding the inspector's script.
    address public immutable inspectorScript;

    // forge-lint: disable-end(screaming-snake-case-immutable)

    /// @param viewerScriptPointer An SSTORE2 pointer to the viewer script.
    /// @param inspectorScriptPointer An SSTORE2 pointer to the inspector script.
    constructor(address viewerScriptPointer, address inspectorScriptPointer) {
        // A STOP byte plus at least one byte of script.
        if (viewerScriptPointer.code.length < 2) {
            revert InvalidViewerScript();
        }
        if (inspectorScriptPointer.code.length < 2) {
            revert InvalidInspectorScript();
        }
        viewerScript = viewerScriptPointer;
        inspectorScript = inspectorScriptPointer;
    }

    /**
     * @notice Draws a scene as a self-contained HTML viewer that can be turned by dragging.
     * @param scene The mesh, camera, light and shading.
     * @param style How the scene is drawn.
     * @param viewer How the viewer behaves.
     * @return The HTML document.
     * @dev Does not validate the scene; {TalismanEngineV1.renderHtml} does.
     */
    function renderHtml(EngineScene memory scene, EngineStyle memory style, ViewerOptions memory viewer)
        external
        view
        returns (string memory)
    {
        DynamicBufferLib.DynamicBuffer memory buf;
        buf.p(
            '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            "<style>html,body{margin:0;width:100%;height:100%;overflow:hidden}#engine{width:100%;height:100%;cursor:grab;touch-action:none;background:"
        );
        // The viewer paints an opaque background and the inversion into its
        // canvas, so a captured frame matches the page; the CSS background
        // only shows until the first draw. A transparent background leaves
        // the inversion to CSS.
        bool opaque = style.background.kind != BackgroundKind.Transparent;
        buf.p(bytes(_cssBackground(style.background, opaque && style.invert)));
        if (style.invert && !opaque) {
            buf.p(";filter:invert(1)");
        }
        buf.p(
            '}canvas{display:block;width:100%;height:100%}</style></head><body><div id="engine"></div><script>var E={'
        );
        _emitMeshData(buf, scene.mesh);
        _emitSceneData(buf, scene);
        _emitStyleData(buf, style, viewer);
        buf.p("};</script><script>");
        buf.p(SSTORE2.read(viewerScript));
        if (viewer.inspector) {
            buf.p("</script><script>");
            buf.p(SSTORE2.read(inspectorScript));
        }
        buf.p("</script></body></html>");
        return buf.s();
    }

    function _cssBackground(Background memory bg, bool inverted) private pure returns (string memory) {
        if (bg.kind == BackgroundKind.Transparent) {
            return "transparent";
        }
        uint256 flip = inverted ? 0xFFFFFF : 0;
        if (bg.kind == BackgroundKind.Solid) {
            return M.hexColor(bg.top ^ flip);
        }
        return string.concat("linear-gradient(", M.hexColor(bg.top ^ flip), ",", M.hexColor(bg.bottom ^ flip), ")");
    }

    /// @dev Top and bottom colours as integers, the same for a solid
    ///      background; nothing for a transparent one, which the viewer
    ///      leaves clear.
    function _bgData(EngineStyle memory style) private pure returns (string memory) {
        Background memory bg = style.background;
        if (bg.kind == BackgroundKind.Transparent) {
            return "";
        }
        uint256 bottom = bg.kind == BackgroundKind.Solid ? bg.top : bg.bottom;
        return string.concat(
            ",bg:[", LibString.toString(bg.top), ",", LibString.toString(bottom), "]", style.invert ? ",inv:1" : ""
        );
    }

    /// @dev Positions go out in millionths of a unit.
    function _emitMeshData(DynamicBufferLib.DynamicBuffer memory buf, EngineMesh memory mesh) private pure {
        buf.p("v:[");
        for (uint256 i; i < mesh.vertices.length; ++i) {
            if (i != 0) {
                buf.p(",");
            }
            buf.p(bytes(_micro3(mesh.vertices[i])));
        }
        buf.p("],f:[");
        for (uint256 i; i < mesh.faces.length; ++i) {
            uint256[3] memory face = mesh.faces[i];
            buf.p(
                bytes(
                    string.concat(
                        i == 0 ? "" : ",",
                        LibString.toString(face[0]),
                        ",",
                        LibString.toString(face[1]),
                        ",",
                        LibString.toString(face[2])
                    )
                )
            );
        }
        buf.p("],c:[");
        for (uint256 i; i < mesh.colors.length; ++i) {
            buf.p(bytes(string.concat(i == 0 ? "" : ",", LibString.toString(mesh.colors[i] & 0xFFFFFF))));
        }
        buf.p(bytes(string.concat("],cm:", mesh.colorMode == ColorMode.PerFace ? "0" : "1", ",n:[")));
        for (uint256 i; i < mesh.normals.length; ++i) {
            if (i != 0) {
                buf.p(",");
            }
            buf.p(bytes(_micro3(M.normalize(mesh.normals[i]))));
        }
        buf.p(bytes(string.concat("],nm:", LibString.toString(uint256(mesh.normalMode)))));
    }

    function _emitSceneData(DynamicBufferLib.DynamicBuffer memory buf, EngineScene memory scene) private pure {
        EngineCamera memory cam = scene.camera;
        buf.p(
            bytes(
                string.concat(
                    ",cam:{e:[",
                    _micro3(cam.eye),
                    "],t:[",
                    _micro3(cam.target),
                    "],u:[",
                    _micro3(cam.up),
                    "],p:",
                    cam.projection == Projection.Perspective ? "0" : "1",
                    ",fov:",
                    M.decimal(cam.fov, 6),
                    ",ex:",
                    _micro(cam.extent),
                    ",n:",
                    _micro(cam.near),
                    "}"
                )
            )
        );
        EngineLight memory light = scene.light;
        buf.p(
            bytes(
                string.concat(
                    ",l:{k:",
                    light.kind == LightKind.Directional ? "0" : "1",
                    ",v:[",
                    _micro3(light.vector),
                    "],fd:",
                    _micro(light.falloffDistance),
                    ",fm:",
                    M.decimal(light.falloffMax, 6),
                    "}"
                )
            )
        );
        EngineShading memory sh = scene.shading;
        buf.p(
            bytes(
                string.concat(
                    ",s:{sd:",
                    LibString.toString(uint256(sh.sidedness)),
                    ",em:",
                    M.decimal(sh.emission, 6),
                    ",df:",
                    M.decimal(sh.diffuse, 6),
                    ",wr:",
                    M.decimal(sh.wrap, 6),
                    ",lc:",
                    LibString.toString(sh.lightColor & 0xFFFFFF),
                    ",al:",
                    M.decimal(sh.ambientLight, 6),
                    ",dl:",
                    M.decimal(sh.diffuseLight, 6)
                )
            )
        );
        buf.p(
            bytes(
                string.concat(
                    ",sp:",
                    M.decimal(sh.specular, 6),
                    ",sh:",
                    LibString.toString(sh.shininess),
                    ",rm:",
                    M.decimal(sh.rim, 6),
                    ",rp:",
                    LibString.toString(sh.rimPower),
                    ",hc:",
                    LibString.toString(sh.highlightColor & 0xFFFFFF),
                    ",ht:",
                    M.decimal(sh.highlightTint, 6),
                    ",ho:",
                    sh.highlightOver ? "1" : "0",
                    "}"
                )
            )
        );
    }

    function _emitStyleData(
        DynamicBufferLib.DynamicBuffer memory buf,
        EngineStyle memory style,
        ViewerOptions memory viewer
    ) private pure {
        buf.p(
            bytes(
                string.concat(
                    ",st:{cull:",
                    LibString.toString(uint256(style.cull)),
                    ",g:",
                    style.gouraud ? "1" : "0",
                    ",sm:",
                    style.seams ? "1" : "0",
                    ",wf:",
                    style.wireframe ? "1" : "0",
                    ",sw:",
                    M.tenths(int256(uint256(style.strokeWidth))),
                    ",ps:",
                    LibString.toString(style.pieceSize),
                    ",mp:",
                    LibString.toString(style.maxPieces),
                    ",size:",
                    LibString.toString(style.size),
                    _bgData(style),
                    "}"
                )
            )
        );
        buf.p(
            bytes(
                string.concat(
                    ",vw:{orbit:",
                    viewer.orbit ? "1" : "0",
                    ",ar:",
                    viewer.autoRotate ? "1" : "0",
                    ",spd:",
                    M.decimal(int256(uint256(viewer.spinSpeed)) * 1e15, 3),
                    ",sd:",
                    LibString.toString(viewer.spinStallMs),
                    ",se:",
                    LibString.toString(viewer.spinEaseMs),
                    ",dt:",
                    viewer.depthTest ? "1" : "0",
                    ",pdb:",
                    viewer.preserveDrawingBuffer ? "1" : "0",
                    "}"
                )
            )
        );
    }

    function _micro(int256 wad) private pure returns (string memory) {
        return LibString.toString(wad / 1e12);
    }

    function _micro3(int256[3] memory v) private pure returns (string memory) {
        return string.concat(_micro(v[0]), ",", _micro(v[1]), ",", _micro(v[2]));
    }
}
