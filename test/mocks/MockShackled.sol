// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {IShackled} from "../../src/shackled/IShackled.sol";

/// @dev Stand-in for the Shackled Genesis contract: token 1 exists and is a
///      single triangular prism placed the way Shackled places its pieces
///      (model around the origin, pushed down -z by `objPosition`).
contract MockShackled is IShackled {
    bool public invert;
    bool public wireframe;
    LightingParams internal _lighting;

    function setInvert(bool value) external {
        invert = value;
    }

    function setWireframe(bool value) external {
        wireframe = value;
    }

    /// @dev The lighting every genesis piece carries, in a given light colour.
    function setGenesisLighting(int256[3] calldata lightCol) external {
        _lighting = LightingParams({
            applyLighting: true,
            lightAmbiPower: 0,
            lightDiffPower: 2000,
            lightSpecPower: 3000,
            inverseShininess: 10,
            lightPos: [int256(-50), 0, 0],
            lightColSpec: lightCol,
            lightColDiff: lightCol,
            lightColAmbi: lightCol
        });
    }

    function tokenSeedHashes(uint256 tokenId) external pure returns (bytes32) {
        return tokenId == 1 ? keccak256("shackled-1") : bytes32(0);
    }

    function generateGenesisPiece(bytes32) external view returns (RenderParams memory p, Metadata memory m) {
        // Laid out as Shackled lays out a prism: the back three vertices
        // first, then the front three, and seven faces with no back triangle.
        p.verts = new int256[3][](6);
        p.verts[0] = [int256(-300), -200, -300];
        p.verts[1] = [int256(300), -200, -300];
        p.verts[2] = [int256(0), 300, -300];
        p.verts[3] = [int256(-300), -200, 100];
        p.verts[4] = [int256(300), -200, 100];
        p.verts[5] = [int256(0), 300, 100];

        p.cols = new int256[3][](6);
        for (uint256 i; i < 3; ++i) {
            p.cols[i] = [int256(187), 171, 7];
            p.cols[i + 3] = [int256(247), 231, 67];
        }

        // Shackled's own order and winding, counter-clockwise from outside.
        p.faces = new uint256[3][](7);
        p.faces[0] = [uint256(3), 4, 5];
        p.faces[1] = [uint256(4), 3, 0];
        p.faces[2] = [uint256(0), 1, 4];
        p.faces[3] = [uint256(5), 4, 1];
        p.faces[4] = [uint256(1), 2, 5];
        p.faces[5] = [uint256(2), 0, 3];
        p.faces[6] = [uint256(3), 5, 2];

        p.objPosition = [int256(0), 0, -2500];
        p.objScale = 1;
        p.backgroundColor = [[int256(255), 226, 150], [int256(238), 255, 150]];
        p.perspCamera = true;
        p.backfaceCulling = !wireframe;
        p.wireframe = wireframe;
        p.invert = invert;
        p.lightingParams = _lighting;

        m = Metadata({
            colorScheme: "Vivid Ink",
            geomSpec: "Extruded",
            nPrisms: 1,
            pseudoSymmetry: "Diagonal",
            wireframe: wireframe ? "Enabled" : "Disabled",
            inversion: invert ? "Enabled" : "Disabled"
        });
    }
}
