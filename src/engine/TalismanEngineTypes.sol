// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @notice Where a mesh's colours attach: one per face, or one per vertex
///         blended across each face.
enum ColorMode {
    PerFace,
    PerVertex
}

/// @notice Which normals the light reads: each face's own, or ones the mesh
///         supplies per face or per vertex.
/// @dev Per-vertex normals give curved surfaces smooth shading. Culling
///      always uses each face's own normal.
enum NormalMode {
    Geometric,
    PerFace,
    PerVertex
}

enum Projection {
    Perspective,
    Orthographic
}

/// @notice A directional light shines one way everywhere; a point light
///         shines outward from a position.
enum LightKind {
    Directional,
    Point
}

/// @notice Which side of a face the light reads.
/// @dev `OneSided` lights the face's own normal. `TwoSided` turns the normal
///      toward the viewer first, so a face seen from behind shades as a front
///      face. `Absolute` keeps the face's own normal but takes the diffuse
///      term as |N.L|, lighting both sides alike.
enum Sidedness {
    OneSided,
    TwoSided,
    Absolute
}

/// @notice Which faces are dropped before drawing. A front face is wound
///         counter-clockwise as the camera sees it.
enum CullFace {
    None,
    Back,
    Front
}

enum BackgroundKind {
    Transparent,
    Solid,
    VerticalGradient
}

/// @notice A triangle mesh: positions, faces, colours and, optionally, normals.
/// @dev Positions are world-space WAD (1e18 is one unit). Each face lists
///      three indices into `vertices`, counter-clockwise on its front side.
///      Colours are 0xRRGGBB; `colors` holds one per face or one per vertex,
///      as `colorMode` says. `normals` is empty for geometric normals, or
///      holds one WAD vector per face or per vertex, as `normalMode` says;
///      the engine normalises them.
struct EngineMesh {
    int256[3][] vertices;
    uint256[3][] faces;
    uint32[] colors;
    ColorMode colorMode;
    int256[3][] normals;
    NormalMode normalMode;
}

/// @notice Where the scene is seen from and how it is projected.
/// @dev All vectors are world-space WAD. `up` need only be roughly upward;
///      it must not be parallel to the line of sight. `fov` is the full
///      vertical field of view in WAD degrees (perspective); `extent` is the
///      world distance from the image centre to its edge (orthographic).
///      Faces with any vertex nearer the camera than `near` are not drawn.
struct EngineCamera {
    int256[3] eye;
    int256[3] target;
    int256[3] up;
    Projection projection;
    int256 fov;
    int256 extent;
    int256 near;
}

/// @notice The single light of a scene.
/// @dev `vector` is the direction the light travels (directional) or its
///      position (point), world-space WAD. A point light with a nonzero
///      `falloffDistance` scales its diffuse term by `falloffDistance / d`,
///      capped at `falloffMax`, where `d` is the distance to the light.
struct EngineLight {
    LightKind kind;
    int256[3] vector;
    int256 falloffDistance;
    int256 falloffMax;
}

/// @notice How a surface takes the light.
/// @dev Evaluated at each corner of each face, with N the face normal, L the
///      direction to the light and V the direction to the eye (all WAD):
///
///        d    = max(0, (N.L + wrap) / (1 + wrap)) * falloff
///        w    = clamp01(emission + diffuse * d)
///        c    = surface * w + lightColor * (ambientLight + diffuseLight * d)
///        s    = specular * max(0, N.H)^shininess + rim * (1 - max(0, N.V))^rimPower
///        h    = highlightColor pulled toward the surface colour by highlightTint
///        out  = highlightOver ? mix(c, h, clamp01(s)) : c + h * s
///
///      with H = normalize(L + V), every channel clamped to 0..255 at the end.
///      The surface colour is never lit past itself by `w`; brightening beyond
///      it takes the additive `lightColor` terms or the highlight.
struct EngineShading {
    Sidedness sidedness;
    int256 emission;
    int256 diffuse;
    int256 wrap;
    uint32 lightColor;
    int256 ambientLight;
    int256 diffuseLight;
    int256 specular;
    uint8 shininess;
    int256 rim;
    uint8 rimPower;
    uint32 highlightColor;
    int256 highlightTint;
    bool highlightOver;
}

/// @notice Everything the engine draws: a mesh, a camera, a light and a surface.
struct EngineScene {
    EngineMesh mesh;
    EngineCamera camera;
    EngineLight light;
    EngineShading shading;
}

/// @notice The backdrop behind the mesh. `top` fills a solid background;
///         a vertical gradient runs from `top` to `bottom`.
struct Background {
    BackgroundKind kind;
    uint32 top;
    uint32 bottom;
}

/// @notice How a scene is drawn, shared by the image and the viewer.
/// @dev `size` is the square canvas edge in pixels. With `gouraud` off every
///      face is filled with the mean of its corner colours. `seams` strokes
///      each filled face in its own paint, closing the hairlines anti-aliasing
///      leaves on shared edges. `wireframe` draws edges only, `strokeWidth`
///      wide in tenths of a pixel. Overlaps resolve by painter's order, and
///      `pieceSize` sets how finely: a face that overlaps another on screen
///      over a shared span of depth is cut into rows of pieces about that
///      many pixels across, and every edge into pieces about that long, each
///      piece ordered by its own depth; faces that overlap nothing stay
///      whole. 0 orders whole faces, which is enough for a mesh that never
///      overlaps itself. `maxPieces` caps the cutting: an edge is cut into at
///      most that many pieces and a face into at most that many rows (so its
///      square in pieces), at most 15, and at least 1 when `pieceSize` is set.
///      `invert` inverts the finished image, background included.
struct EngineStyle {
    uint16 size;
    Background background;
    CullFace cull;
    bool gouraud;
    bool seams;
    bool wireframe;
    uint16 strokeWidth;
    uint16 pieceSize;
    uint8 maxPieces;
    bool invert;
}

/// @notice How the interactive viewer behaves.
/// @dev The viewer turns the mesh about the world origin. `spinSpeed` is in
///      milliradians per second about the camera's up axis; the spin holds
///      still for `spinStallMs` after load, then eases up to speed over
///      `spinEaseMs`; five seconds after a drag it eases up to speed again
///      over `spinEaseMs`, without the hold. `depthTest`
///      resolves overlaps per pixel where the browser supports it, instead of
///      by painter's order. `preserveDrawingBuffer` lets a still be captured
///      from the canvas. `inspector` adds a panel, opened with the I key, that
///      shows how the viewer draws and can switch its backend, culling and
///      light.
struct ViewerOptions {
    bool orbit;
    bool autoRotate;
    uint16 spinSpeed;
    uint16 spinStallMs;
    uint16 spinEaseMs;
    bool depthTest;
    bool preserveDrawingBuffer;
    bool inspector;
}

/// @notice A scene projected and lit, ready to draw: what {TalismanEngineV1}
///         hands {TalismanEngineSvgV1}.
/// @dev Indexed by face. `order` lists the faces to draw, farthest first;
///      `sx` and `sy` are each corner's screen position in tenths of a pixel
///      (y down), `depth` its distance along the camera's line of sight, and
///      `colors` its lit 0-255 channels.
struct EngineFrame {
    uint256[] order;
    int256[3][] sx;
    int256[3][] sy;
    int256[3][] depth;
    int256[3][3][] colors;
}
