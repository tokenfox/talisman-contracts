// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {TalismanForms} from "./TalismanForms.sol";
import {TalismanGeneratorV2} from "./TalismanGeneratorV2.sol";
import {TalismanMaterials} from "./TalismanMaterials.sol";
import {TalismanStlRenderer} from "./TalismanStlRenderer.sol";

/// @title TalismanStlRendererV2
/// @notice Writes a talisman as a 3D model (binary STL) from its traits.
/// @dev The same generator and STL writer as RendererV2 and RendererV3, so the
///      bytes are theirs.
contract TalismanStlRendererV2 {
    // forge-lint: disable-start(screaming-snake-case-immutable)
    TalismanMaterials public immutable materials;
    TalismanGeneratorV2 public immutable generator;
    // forge-lint: disable-end(screaming-snake-case-immutable)

    constructor(TalismanMaterials materialsContract, TalismanGeneratorV2 generatorContract) {
        materials = materialsContract;
        generator = generatorContract;
    }

    /**
     * @notice A talisman's 3D model as binary STL, with each facet's colour.
     * @param materialId The talisman's material.
     * @param form The talisman's form.
     * @param cores The talisman's core count.
     * @param seed The talisman's seed.
     * @return The STL file's bytes.
     */
    function stlFromTraits(uint8 materialId, TalismanForms.ShapeForm form, uint8 cores, uint16 seed)
        external
        view
        returns (bytes memory)
    {
        TalismanMaterials.Material memory mat = materials.getMaterial(materialId);
        TalismanGeneratorV2.Talisman memory tal =
            generator.generate(mat, materialId, form, cores, generator.tierFromCores(cores, mat.essence), seed);
        return TalismanStlRenderer.renderStlBytes(tal.triangles, tal.materials, "Talisman", tal.material.reflectance);
    }
}
