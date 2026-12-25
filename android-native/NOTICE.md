# Orbitals for Android: notices

This app contains no Lossless Scaling code or files.

It is a fan project and contains no part of the game. It is not made, endorsed or approved by the makers of Orbitals or by Nintendo.

**Licence.** The app as a whole is free software under the GNU General Public License, version 3 or later, and comes without any warranty. The complete source code is supplied with the download. Parts under other licences, listed below, keep those licences. Their full texts are in `LICENCES-ORBITALS.txt`, which the app shows under *About > Licence texts*.

## What the app is based on

- [nxnative](https://github.com/seedds/nxnative) by seedds: MIT. Also the source of the list of compute shaders built in advance.
- [Banana Native](https://git.eden-emu.dev/moceure/BananaNative) by moceure and contributors, the Android launcher and host.
- Changes for Orbitals, made in 2026: showing the second player's view on another device, online play between two devices, one full view for each player, the launcher's pages and appearance, and fixes for memory and graphics. They are under the same terms as the files they are in. The app icon is this project's own drawing.

## Code under the GPL, version 3 or later

- Drawing of mesh shaders through compute, after [Hokkaido](https://github.com/pavelgajdo/Hokkaido) by pavelgajdo.
- Translation of Switch 2 task and mesh shaders, ported from [switch2mac](https://github.com/azmasm/switch2mac) by azmasm, whose part comes from [Eglantine](https://github.com/djihads80/eglantine) by djihads80.

## Host and graphics

- [Anka Native](https://github.com/EddizEge/AnkaNative) by EddizEge: MIT. File-backed memory pools, shader code pools, the control of adb commands and the design of the texture pool's read reports.
- Swap2-Native contributors: MIT. Occlusion queries.
- [Peanuts Native](https://github.com/igawa6/peanuts-native): preparation tools, host fixes and graphics changes by Allanaire Tapion, Alliance-Sky, Musaddik Temkar, darth0n3, Eduard Golub, Filip722, g0giberry, GJR787878, Greg, huangwenjun0802-dotcom, igawa6, intermission88, Kyler, KylerN45, NeeKinG-bot, Ross Messing, SennNova, 𝕏0L0™, tapionallanaire and zeedif.
- [Snapdragon Game Super Resolution 1 and 2](https://github.com/SnapdragonStudios/snapdragon-gsr) by Qualcomm Innovation Center, Inc.: BSD-3-Clause. Adapted to this app's shaders.
- AMD FidelityFX Super Resolution 1 and 3.1 by Advanced Micro Devices, Inc.: MIT.
- [libadrenotools](https://github.com/bylaws/libadrenotools) and [liblinkernsbypass](https://github.com/bylaws/liblinkernsbypass) by Billy Laws: BSD-2-Clause. Loading of graphics drivers.
- [Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers) by The Khronos Group Inc.: Apache-2.0 or MIT.
- `nvn.h` by h1k421: MIT. Texture layout from [deko3d](https://github.com/devkitPro/deko3d) by fincs: zlib licence.
- [bc7enc](https://github.com/richgel999/bc7enc) by Richard Geldreich, Jr.: MIT or public domain. Texture compression.
- [dlmalloc](https://gee.cs.oswego.edu/pub/misc/malloc.c) by Doug Lea: MIT-0.

## Network, video and sound

- [dht](https://github.com/jech/dht) by Juliusz Chroboczek: MIT, with small changes. Finds the other player for online play.
- [Monocypher](https://monocypher.org) by Loup Vaillant and others: BSD-2-Clause or CC0-1.0. Encrypts the connection.
- [Mbed TLS and TF-PSA-Crypto](https://github.com/Mbed-TLS/mbedtls): Apache-2.0. [nghttp2](https://github.com/nghttp2/nghttp2): MIT.
- [dav1d](https://code.videolan.org/videolan/dav1d) by VideoLAN and the dav1d authors: BSD-2-Clause. [libvpx](https://chromium.googlesource.com/webm/libvpx) by the WebM Project authors: BSD-3-Clause with a patent grant. [stb_vorbis](https://github.com/nothings/stb) by Sean Barrett: MIT or public domain.

## Preparing the game

- Shader translator from Ryujinx, with changes: MIT. It also contains work from [MacNativeGames](https://github.com/ly05010419/MacNativeGames) (MIT), and follows [nx2android](https://github.com/shirai91/nx2android) by Tung Pham (MIT). It is compiled with [.NET](https://github.com/dotnet/runtime) (MIT) and uses Gommon by Evan Husted and Microsoft.IO.RecyclableMemoryStream (both MIT).
- [SPIRV-Tools and SPIRV-Headers](https://github.com/KhronosGroup/SPIRV-Tools) by The Khronos Group Inc.: Apache-2.0.
- [CPython](https://www.python.org/): PSF License, with the software it incorporates, including Expat, libffi, libmpdec, bzip2 and liblzma.
- [Capstone](https://www.capstone-engine.org/): BSD-3-Clause. [python-lz4](https://github.com/python-lz4/python-lz4): BSD-3-Clause, with [LZ4](https://github.com/lz4/lz4) by Yann Collet: BSD-2-Clause.
- [Zstandard](https://github.com/facebook/zstd) by Meta Platforms, Inc. and affiliates: BSD-3-Clause. Also used while playing. Its variant ZBIC was documented by [Atmosphère](https://github.com/Atmosphere-NX/Atmosphere) and Yannik Marchand's [zbic](https://github.com/kinnay/zbic); no code of theirs is used.

## Graphics driver, fonts and libraries

- [Mesa](https://gitlab.freedesktop.org/mesa/mesa) Turnip 27.0.0-20261107-r3: MIT, with the C++ library under Apache-2.0 with LLVM exceptions. It is the unchanged file from [The412Banner/Banners-Turnip](https://github.com/The412Banner/Banners-Turnip/releases/tag/v27.0.0-20261107-r3), SHA-256 `da624c061497021548d84e0c2fc7a0bea340fc8c1bb2386c33701db6fc03c77c`. The app shows its licences under *About > Graphics driver licences*.
- Other drivers are not included. If you choose one, the app downloads it from its author's page on GitHub: [Swap2 Turnip](https://github.com/mamcjr/Swap2-Turnip), [Mesa Turnip](https://github.com/The412Banner/Banners-Turnip) or [Mr. Purple Turnip](https://github.com/MrPurple666/purple-turnip). Each keeps its own licence.
- [Barlow](https://github.com/jpt/barlow), [Unbounded](https://github.com/googlefonts/unbounded) and [Noto Sans](https://github.com/notofonts): SIL Open Font License 1.1. The button symbols in the game's text are this project's drawings with letters from Noto Sans.
- Kotlin standard library by JetBrains: Apache-2.0.

## Findings from other projects

No code was copied from [kartnative](https://github.com/pahorema/kartnative) by pahorema (textures written by the graphics chip, mesh shader headers) or from yuzu (texture detail levels), but some fixes follow what they found out.

Thank you to everyone listed here.
