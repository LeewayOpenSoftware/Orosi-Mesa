# Orosi-Mesa

Orosi-Mesa is the Leeway Open Software adaptation of the **Mesa 3D Graphics
Library** for the **Orosi** operating system. It provides Orosi's OpenGL
(WGL ICD) and Vulkan implementations — `llvmpipe`, `softpipe`, `lavapipe`, and
the Direct3D 12 gallium path — built from **official upstream Mesa**
(<https://gitlab.freedesktop.org/mesa/mesa>) with an independently maintained
Orosi integration layer.

## Repository layout

- **`main`** — the Orosi-Mesa trunk: this overview and the Orosi integration
  materials.
- **`upstream/main`** — a clean, unmodified mirror of official upstream Mesa.
  It is never rewritten and carries no Orosi changes, so upstream rebases stay
  clean.
- **`orosi/<mesa-version>`** (e.g. `orosi/26.3`) — the Orosi integration branch
  for a pinned upstream release, carrying a documented patch series (the
  Windows / WGL + D3DKMT winsys glue) on top of that release.
- Release tags (`mesa-26.2.*`, `mesa-26.3.*`, branchpoints) are mirrored from
  upstream unchanged.

## Licensing

**All Mesa licences, copyright notices, and SPDX headers are preserved
unchanged.** Mesa is distributed under the MIT (Expat) licence together with the
additional per-component licences documented upstream (`docs/license.rst` and
the per-file SPDX identifiers); Orosi-Mesa does not alter any of them. The Orosi
integration layer is contributed under the same terms as the files it
accompanies, with full provenance retained.

## Independence

Orosi-Mesa is independent software maintained by Leeway Open Software. It is
**not** a ReactOS project and is **not** derived from any ReactOS-named Mesa
fork; it is built directly from official upstream Mesa.
