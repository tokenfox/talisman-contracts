// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// @title IShackled
/// @notice The read surface of the Shackled Genesis contract that
///         {ShackledTalisman} renders from: each token's seed hash, and the
///         generator that turns a seed hash into geometry, colours and traits.
/// @dev The structs mirror `ShackledStructs` field for field, so the ABI
///      decodes the live contract's return data unchanged.
interface IShackled {
    struct Metadata {
        string colorScheme;
        string geomSpec;
        uint256 nPrisms;
        string pseudoSymmetry;
        string wireframe;
        string inversion;
    }

    struct LightingParams {
        bool applyLighting;
        int256 lightAmbiPower;
        int256 lightDiffPower;
        int256 lightSpecPower;
        uint256 inverseShininess;
        int256[3] lightPos;
        int256[3] lightColSpec;
        int256[3] lightColDiff;
        int256[3] lightColAmbi;
    }

    /// @dev `faces` index into both `verts` and `cols`; colours are 0-255 per
    ///      channel. The camera sits at the origin looking down -z.
    struct RenderParams {
        uint256[3][] faces;
        int256[3][] verts;
        int256[3][] cols;
        int256[3] objPosition;
        int256 objScale;
        int256[3][2] backgroundColor;
        LightingParams lightingParams;
        bool perspCamera;
        bool backfaceCulling;
        bool invert;
        bool wireframe;
    }

    function tokenSeedHashes(uint256 tokenId) external view returns (bytes32);

    function generateGenesisPiece(bytes32 tokenHash) external view returns (RenderParams memory, Metadata memory);
}
