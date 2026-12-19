# Asset sources

## Winter ground textures

All from [Poly Haven](https://polyhaven.com), license [CC0 1.0](https://polyhaven.com/license) (public domain,
checked on 2026-12-19). Photographic scans, not procedural.

| Folder in assets/environment/ground | Asset | Author | Used for |
|---|---|---|---|
| dry_grass | [Withered Grass](https://polyhaven.com/a/withered_grass) | Charlotte Baglioni | dry straw grass, the base layer |
| meadow | [Forest Ground 01](https://polyhaven.com/a/forrest_ground_01) | Rob Tuytel | olive grass; half desaturated and tinted in the shader |
| soil | [Brown Mud 02](https://polyhaven.com/a/brown_mud_02) | Rob Tuytel | bare soil |
| mud | [Brown Mud 03](https://polyhaven.com/a/brown_mud_03) | Rob Tuytel | wet mud, wheel tracks |
| gravel | [Brown Mud Rocks 01](https://polyhaven.com/a/brown_mud_rocks_01) | Rob Tuytel | gravel patches, road |
| snow | [Snow 02](https://polyhaven.com/a/snow_02) | Rob Tuytel | snow; lightened in the shader |

- Downloaded: 2K JPG (2048 x 2048), 24 files, 61 MB. Maps: Diffuse, nor_gl (OpenGL normal), arm (occlusion,
  roughness, metal) and Displacement. The metal map is not used.
- Changed by tools/bake_ground_textures.gd: resized to 1K and packed into two PNG files per material.
  `*_albedo_height.png` is colour + height (centred and scaled to a common range);
  `*_normal_rough_ao.png` is normal x, normal y, roughness, occlusion.
- The originals are not in the repository. They are in `C:/Dev/Epirus1940_AssetSources/ground/<asset>/`, as
  Diffuse.jpg, nor_gl.jpg, arm.jpg and Displacement.jpg. They are only needed to pack the textures again.
  For 2K textures, change LAYER_SIZE in the tool.

## Made for this project

- assets/environment/masks/ground_noise.png: procedural noise that places the materials.
- assets/environment/masks/rural_road_field.exr: distance from the road, baked from
  resources/environment/rural_road_curve.tres.
