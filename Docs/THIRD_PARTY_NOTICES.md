# 第三方组件声明

本工程内置以下开源代码，均为源码级引入（无动态库依赖）。

## zstd

- 文件：`WallpaperMobile/ThirdParty/zstd_single.c`
- 来源：<https://github.com/facebook/zstd>（`dev` 分支配 `lib/` 下的解码器）
- 生成方式：`Tools/vendor_codecs.py` 把 `zstddeclib-in.c` 列出的翻译单元与其头文件内联成单文件
- 许可证：**BSD-3-Clause**

```
Copyright (c) Meta Platforms, Inc. and affiliates.
All rights reserved.

Redistribution and use in source and binary forms, with or without modification,
are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.
3. Neither the name of the copyright holder nor the names of its contributors
   may be used to endorse or promote products derived from this software without
   specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR
ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
(INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

## LZMA SDK（LzmaDec）

- 文件：`WallpaperMobile/ThirdParty/LzmaDec.c`、`LzmaDec.h`、`7zTypes.h`、`Precomp.h`
- 来源：<https://github.com/ip7z/7zip>（`C/`）
- 许可证：**Public Domain**（Igor Pavlov）
- 说明：`Precomp.h` 是本工程提供的最小替代，仅为去掉 Windows 相关依赖。

## zlib

- 使用方式：系统 `libz.tbd`（`-lz`），未内置源码
- 许可证：zlib License（随 iOS SDK 提供）

## WallpaperMobile（上游）

- 来源：<https://github.com/XiongFangzhou/WallpaperMobile>
- 许可证：**MIT**
- 本工程为其 iOS 原生移植，沿用了数据模型、算法、界面规格与中文文案。

## 商标声明

WallpaperMobile 是独立第三方项目，与 Valve、Steam、Wallpaper Engine 及其开发者无关联。
Steam 与 Wallpaper Engine 是各自所有者的商标。创意工坊作品的版权归原作者所有，
请只下载和使用你有权使用的内容。