# WallpaperMobile 场景（Scene）引擎规格 · iOS / OpenGL ES 3.0 + JavaScriptCore

源：`android/src/dev/workshopvideo`（commit 89f4b40），数值与阈值均取自代码，非文档推测。行号省略，函数名可 `grep` 定位。

**总判断**：架构是「下载期转换 + 运行期只读扁平包」。作者资产（PKG/TEX/HLSL/SceneScript）全部在转换阶段被降解成 PNG + GLSL ES 3.00 + `wallpaper-mobile.json`；运行期只剩两个 JS 宿主（着色器/脚本各一个）和一套 2D 合成器。iOS 端要复刻的是 **`WallpaperContent.scene()` 读取器 + `SceneGpu` 合成器 + `SceneEffectRunner` + `SceneScripts`**，不是 Wallpaper Engine 格式本身。

## 1. 场景包格式

### 1.1 容器（`core/ContentArchive`）

```
[u32le hdrLen=8..32][ASCII magic，须匹配 PKG[VM][0-9]{4}]   ← 实测 PKGV0023 / PKGM0001
[u32le count=1..20000]
count × { [u32le nameLen=1..1024][UTF-8 name][u32le offset][u32le length] }
base = 表末尾文件指针；每个条目数据在 base+offset，长 length
```
条目内两种编码，靠首 8 字节自判别：直接明文；或 `[u64le 解压总长(hi 必须=0，且 >entry.length)]` 后跟若干 `[u32le 块解压长][u32le 块压缩长][LZ4 块]`（块 ≤32 MiB，总长必须精确吻合）。同名条目只允许**逐字节相同**（真 PKGV0023 有重复字体）。ZIP（`0x504b0304/0x504b0506`）走 `java.util.zip`，路径经 `ContentArchive.path()` 规范化（禁 `..`、绝对路径、`:`、NUL）。

### 1.2 嵌套扁平化（`WallpaperPackage.normalize`）

最多下钻 4 层：`project.json.type ∈ video|image|scene`；scene 的入口 = `project.json.file`，缺省时回落到 `scene.pkg`；若是 JSON 则停（已是松散场景）。逐层把父包条目按名字覆盖成一张**无压缩 ZIP（level 0）**给后续解析器。任何"包里再套包"最终都变成同构平面包。

### 1.3 资源类型（`WallpaperContent.asset` + `core/TexturePixels`）

| 资源 | 结构 |
|---|---|
| TEX 贴图 | `TEXV0005`+`TEXI0001`，u32 format/flags/texW/texH/imgW/imgH/…，`TEXB0001..0004`，u32 imageCount（只支持 1）；format 0=RGBA8 1=RGB8 4=DXT5 6=DXT3 7=DXT1 8=RG88 9=R8；flags `&2`=ClampUVs、`&4`=精灵动画、`&32`=视频；mip 表 `[w,h,(compressed,uncompressed,)bytes,(LZ4)]`，选首个「边长 ≤2048 且 ≤8 Mi 像素」的 mip |
| 精灵动画 | 帧表 `TEXS0001`(整型)/`0002`(浮点)/`0003`(浮点+2 字段)，帧 = `(image=0, seconds, x, y, w, skewY, skewX, h)` 归一化到 imgW/imgH；skew 非零（旋转帧）拒绝 |
| 视频纹理 | flags `&32`；`TEXB0004` 内首 mip 就是完整 MP4（偏移处 `....ftyp`），`mp4Range()` 只读头部即可流式导出 |
| 图片 | 普通 PNG/JPEG/WebP，`inSampleSize` 收敛到 ≤2048 边长 |
| 模型/材质 | `image` → `models/*.json`（`material`、`passthrough`、`fullscreen`、`solidlayer`、`puppet`）→ `materials/*.json` `passes[]{shader,textures,blending,combos,constantshadervalues}` |
| 着色器 | `shaders/<shader>.vert|.frag`（WE HLSL 方言）+ `shaders/*.h` 头文件 |
| 骨骼 | `MDLV0023`：`MDLS0004`（骨骼，2D 仿射取 m00,m01,m10,m11,m12,m13）、网格 `0x0180000F`（80 B/顶点：pos3+nrm3+tan4+骨骼4+权重4+uv2，后接 u16 索引）、`MDLA0006`（烘焙动画，36 B/帧）、`MDAT0001`（挂点） |
| 粒子 | `particle/*.json`（emitter/initializer/operator/renderer/controlpoint/maxcount）+ 材质贴图 |
| 音频/3D 模型 | 不解析（仅计数进报告） |

### 1.4 场景描述

`scene.json`：必须有 `general.orthogonalprojection{width,height}`（1..16384），否则直接失败；`objects[]` ≤4096；`general` 含 clearcolor/camera*/bloom*/zoom；`project.json.general.properties` 是作者属性表（值形如 `{"value":…}`，可再嵌 `{"user":name}` 绑定与 `{"user":{name,condition}}` 条件）。`{user:…}` 绑定在解析期全部就地求值（`SceneAdapter.resolve`），带条件的布尔化。

### 1.5 输出中间格式 `WallpaperMobileScene/1`（ZIP）

`wallpaper-mobile.json`（根）：`format,width,height,adapted,adaptation(中文报告),effects,camera{shake{speed,amplitude,roughness}},bloom{enabled,strength,threshold,tint,*Property},properties{作者属性+targets},layers[],scripts:"scripts.json"`。同包写 `layers/N.png`（PNG-100）、`N.mdl`、`N.mp4`（**STORED 未压缩**，`videoHeader` 记录本地头偏移）、`N-particles.json`、`N-effects.json`、`fx-N-k-s.png`（特效贴图）、`xray-N.png`、字体文件、`scripts.json`。

层 JSON 键（全部可选，缺省即默认），按用途分组：

- 几何/合成：`file,x,y,width,height,rotation,depth,opacity,base[w,h],shape[4],chain[[[o,sx,sy,ang],[3×prop]]],compose,fullscreen,bounded,source,group,attach{layer,name,x,y,angle},frame[5],objectId`
- 外观：`visible,when[[name,cond]],alphaProperty,tint,tintProperty,textureProperty,blend,additive,frames[[u0,v0,u1,v1,sec]]`
- 子资源：`puppet,puppetSize,tracks[[id,rate,blend,additive]],videoFile,videoHeader,particlesFile,effectsFile,xrayFile,xraySize`
- 文字：`textLayer,fontName,fontFile`；`textLayer` 内部 = `{value,align,valign,pointsize,maxwidth,maxrows,limitrows,limitwidth,opaque,density,color:"r g b",background:"r g b",valueProperty?,sizeProperty?}`

`N-effects.json` 为数组，元素 `{name,textures[],uniforms{},group,copy|vertex+fragment,finger,clamp[],target,fbos[],bound{},when[],scripted{},scriptedVisible,scriptOff,userTextures{},bind{slot:name}}`。

预算（`core/SceneBudget`）：解码像素上限 = clamp(总内存/60/4, 16..40 MP)，低内存设备 8 MP；转换时按 `DISPLAY_EDGE=3000` 与预算整体等比降采样，**不丢图层**。`SceneAdapter.VERSION=47`，配合 `SceneReconversion` 用「转换器版本 + 引擎素材 manifest」判定是否需要重转。

## 2. 图层模型

### 2.1 字段（源 `objects[]` → 转换后 `layers[]`）

| 字段 | 来源 | 语义 |
|---|---|---|
| kind | `image`/`text`/`particle`/`shape`/`sound`/`model`/`camera` | 转换器识别；sound/model 丢弃 |
| 变换 | `origin`(场景像素, y 上, 默认画布中心)、`size`、`scale`、`angles`(弧度, 取 z)、`parallaxDepth` | 迁移为 `x = ox - w/2`、`y = H - oy - h/2`、`rotation = -deg(angles.z)`，`w=size.x*|scale.x|`、`h=size.y*|scale.y|` |
| 镜像/倾斜 | `scale` 负号、`angles.x/.y` | 折成 2×2 `shape{m00,m01,m10,m11} = {sgnX·cos θy, -sgnY·sin θx·sin θy, 0, sgnY·cos θx}`（欧拉序 z·y·x，正交投影近似） |
| 父子 | `parent`、`attachment` | 转换期把父链复合进世界变换 `world()`；带 attachment 的走骨骼挂点；全链 ≤16 深 |
| 属性绑定链 | 父/子 origin/scale/angles 上带 `{user:…}` | 保留 `chain[] + chainBind[][]`，运行期 `place()` 重算 |
| 混合 | `colorBlendMode`(0..32)、材质 `blending:"additive"` | `blend`、`additive` |
| 透明 | `alpha`(0..1) + `alphaProperty` | 运行期 `opacity = user[prop] ?? alpha` |
| 颜色 | `color` → `tint`(乘算) | 文字不透明背景时不 tint |
| 可见性 | `visible` + 父链（`disablepropagation` 断链）+ `{user:…}` 条件 | `visible`、`savedVisible`、`when[]`；脚本改写的隐藏层仍保留并 `visible:false` |
| 关键帧 | `animationlayers[]`（骨骼剪辑）与精灵帧表 | `tracks[[animationId,rate,blend,additive]]`、`frames[]`+`region(seconds)` 循环 |
| 文字 | `text,pointsize,font,color,padding,horizontalalign,verticalalign,anchor,opaquebackground,backgroundcolor,limitrows,maxrows,limitwidth,maxwidth` | `textLayer` + 预烘焙位图 + `density` |
| 特效 | `effects[]`（实例：`file,visible,passes[].textures/combos/constantshadervalues/usertextures`） | `effectsFile` 里的 GLSL 步骤组 |
| 合成角色 | `models/*.json` 的 `passthrough/fullscreen/solidlayer`、对象 `shape:"quad"` | `compose/fullscreen/bounded/group` |

### 2.2 坐标系与缩放

场景坐标：像素、**y 向上**、原点画布中心（脚本看到的就是这个）；层矩形：左上原点、**y 向下**。二者靠 §2.1 变换行的三个公式互转。渲染时 `SceneGeometry.pose(camera, W,H, x,y,w,h, rotation, shape)` 输出 `{origin, axisX, axisY}`（裁剪空间 -1..1 的仿射基），顶点着色器 `gl_Position = origin + point.x*axisX + point.y*axisY`，`point` 是层内 0..1（y 向下）。相机：`CanvasCamera.frame` 给 `scaleX/scaleY/x/y/angle`，`fit=true` 取 min 缩放（contain），`false` 取 max（cover）并补偿旋转；`cameraX/Y/zoom`（脚本相机）在 fit 之外再叠乘。

### 2.3 父子与挂点

`world()`：`x,y,sx,sy,a` 从子向根逐级 `x = po.x + (x*ps.x)·cos a - (y*ps.y)·sin a`（同式换 sin/cos 求 y），`sx*=ps.x, sy*=ps.y, a+=pa.z`。父层出现负缩放或 x/y 旋转即拒绝（"父图层镜像或 3D 旋转"）。挂点：`puppet.attachment(name, pose)` 给模型空间点与角度，先把子层局部原点旋转平移进挂点坐标系再走父变换。

### 2.4 合成顺序

`layers[]` 数组顺序即绘制顺序（后画的在上）。`group >= 0` 的层不参与顶层循环，而是由 `group` 指向的合成层递归绘制。`compose`（passthrough）层：先把所有 `group==自身下标` 的子层画进自己的 FBO，再对自己的结果跑特效，最后按自身 opacity 合成；`bounded`（有 size 的合成层）用本层矩形大小的 FBO 并裁剪子层，`fullscreen` 层则以"当前画面"为初始内容（对应 `_rt_FullFrameBuffer`）。`source`（默认隐藏但被别的层特效采样）只在被采样时渲染，且不直接显示。

### 2.5 可见性与作者属性

`shown = visible && all(when 条件成立)`；条件值 `= options["user."+name] ?? properties[name].value`，`cond==null` 表示"开关为真"，否则字符串相等。`applyUser(options)` 在每帧开头按 options 的 `user.*` 快照做一次（key 未变则整段跳过）：重算 `chain` 位置、`tint`、`textureProperty` 贴图、特效 `when`/`bound` uniform/`userTextures`、粒子 override、文字 value/pointsize。

## 3. 渲染管线

### 3.1 每帧步骤（`SceneGpu.draw`）

1. `scene.applyUser(options)`；`scene.animate(seconds)`（粒子推进、骨骼姿态、挂点跟随）；`refreshTexts(retired)` 重画变脏的文字并回收旧位图。
2. 视频层：新帧 `updateTexImage` → 拷进普通 2D 纹理（层与特效都当图片采样）。
3. **不读帧/不读他层的特效先跑**：每层 ping-pong 结果纹理记入 `processed[i]`。
4. `viewport(0,0,画布宽高)`；颜色调整矩阵（亮度/对比/饱和/色相 → `PictureColors.matrix`）与 bias。
5. `glBlendFunc(ONE, ONE_MINUS_SRC_ALPHA)`，按顺序画 `group<0` 的层（每层包在 `drawSafely` 里，单层 GL 异常只丢该层）。
6. 场景 bloom（若有）；关闭混合、释放顶点数组。
7. 由调用方把画面贴到屏幕（引擎只往当前 FBO 画）。

`layer` 绘制：若特效**读帧**或**读他层结果**，则在此时才跑（`withFrame` 先把当前画面 `glCopyTexSubImage2D` 成 backdrop 供 `_rt_FullFrameBuffer` / `_rt_imageLayerComposite_<id>_a` 采样）。然后：粒子层走粒子程序；`blend!=0` 走混合程序（拷贝 backdrop、禁用混合、写不透明）；`additive` 用 `(ONE, ONE)`；否则主程序。X-ray：指针按下且 `xray` 开关开时，在同一位置再画一遍 reveal 图，`reveal.z` 给半径（用 `gl_FragCoord` 距离做 smoothstep 圆形遮罩）。

### 3.2 离屏 FBO 链

| 缓冲 | 尺寸 | 备注 |
|---|---|---|
| 特效 ping-pong | `min(1, 1440/max(源宽·区宽,源高·区高))` 缩放后 | 每层一对 `{frame,texture}`，尺寸变化即重建 |
| 特效命名缓冲 `fbos[]` | 层结果是 `w/scale`（scale 1..16） | ≤8 个/层，固定尺寸缓冲不支持 |
| 合成层缓冲 | `min(maxTexture,4096)` 且 `sqrt(2·屏像素/(w·h))` 收敛 | 允许 ±25% 抖动复用，避免翻页时每帧重建 |
| backdrop（画面副本） | 屏尺寸 | 供 blend 程序与"读帧"特效 |
| bloom | 1/4 一张 + 1/8 两张 + 全帧副本 | 见 §3.4 |
| 视频拷贝 | ≤maxTexture | 外部纹理 → 2D 纹理中转 |

### 3.3 blend 模式 → GL

基准状态：**预乘 alpha** + `(ONE, ONE_MINUS_SRC_ALPHA)`；`additive` 层 `(ONE, ONE)`；`blend!=0` 的层不启用 GL 混合，而是采样 backdrop，在着色器里算 `ApplyBlending(mode, dst, src, a)` 后写 `vec4(rgb, 1.0)`。`ApplyBlending` 来自 `android/assets/we-blending.glsl`（同样是**生成物**：`tools/bundle_shader_translator.py::export_blending()` 从 vendored `renderer-glsl.js` 抽出的 WE `common_blending.h` 重建子集，只有函数、**没有 `#version` 行**），编译时被拼进 `blendFragment()` 的 ES 3.00 片元源码，所以 iOS 侧也是"取这段文本 + 拼一段 main"。多通道特效里 `BLENDMODE` 作为 combo 传进翻译器，走的是另一条路（着色器自己调 `ApplyBlending`）。

编号即 WE `common_blending.h` 的 `BLENDMODE`：1 Darken(min(B,A))、2 Multiply、3 ColorBurn、4/20 Subtract(`max(A+B-1,0)`)、5 裸 min、6 Lighten、7 Screen、8 ColorDodge、9 Add(min(A+B,1))、10 裸 max、11 Overlay、12 SoftLight、13 HardLight、14 VividLight、15 LinearLight、16 PinLight、17 HardMix、18 Difference、19 Exclusion、21 Reflect、22 Glow(Reflect 换参)、23 Phoenix、24 Average、25 Negation、26 Hue、27 Saturation、28 Color、29 Luminosity、30 Tint、31 Add(带 opacity 权重)、32 `mix(A, A+A*B, opacity)`。

opacity 只在 0/5/10/30/31/32 之外的分支再套一次 `mix(A, r, opacity)`；5/10 原式无权重，调用方需补 `mix(dst, r, a)`。HSL 系（26..29）与 VividLight 依赖 `RGBToHSL/HSLToRGB`，必须与 GLSL 逐式一致，否则色相层会偏。

### 3.4 色彩与 alpha 约定

- 8 bit sRGB，**不做线性化**，不做 HDR/tonemap；`mediump` 计算、`highp` 仅翻译器输出的片元着色器用。
- 位图上传是**预乘 alpha**（Android `Bitmap` 即预乘）；而特效链输出是**直通 alpha**（WE shader 语义）。因此层着色器用 `straight` uniform 切换：`straight>0.5` 直接取 `col.rgb`，否则 `col.rgb/col.a`，最后统一输出 `vec4(color*alpha, alpha)`。
- 图层着色器：`rgb = tint * (col.rgb/col.a)` → `rgb = clamp(colors*rgb + colorBias, 0, 1)` → `alpha = col.a*opacity*mask` → 输出 `vec4(rgb*alpha, alpha)`。`colors` 是亮度/对比/饱和/色相的 3×3（`PictureColors.matrix`），`colorBias` 取该矩阵第 4 列。注意 tint 在颜色矩阵**之前**。
- bloom：`threshold/strength/tint` 在 1/4 尺寸做 down-sample（4 tap 均值 → `max(rgb)` 阈值 → 减灰度再 ×2 增强）；两张 1/8 用 13 tap 高斯（w = 0.171834/0.156756/0.119007/0.075189/0.039533/0.017298/0.006299，步长 = 8 个全帧 texel）先 x 后 y；最后 `glBlendFuncSeparate(ONE, ONE, ZERO, ONE)` 加法合并，保留原 alpha。

## 4. 着色器

### 4.1 翻译器输入输出契约

`SceneEffects.Translator` → 资产里 `we-shader-translator.js`（**生成物**，`tools/bundle_shader_translator.py` 由 `third_party/we-scene` 打包，MIT，未入库）：

```
weTranslateShader(JSON字符串{vertex,fragment,combos{NAME:number},includes{FILE.h:text}})
  → JSON字符串{vertex,fragment}
```
两端各调一次 `hlsl2glsl(source, 'vert'|'frag', combos, resolveInclude, 另一端的源码)`。输出必定以 `#version 300 es` 开头、`precision highp float`，片元里的 `gl_FragColor` 已改写成 `out vec4 fragColor`；顶点属性名固定 `a_Position`(vec3)、`a_TexCoord`(vec2)（`SceneEffectRunner.program()` 就按这两个名字取）。入口层还做两处修补：无条件 `uniform` 上移到首个 `#include` 之前（WE 允许头文件先用后声明），以及 `float(int(x))` 的 `%` 操作数解包。`combos` = 材质 `combos` + 实例 `passes[].combos`，再加"该槽位在材质/实例里指定了贴图"时把该槽位注解里的 `combo` 置 1；`#include` 解析优先包内 `shaders/*.h`，其次引擎素材目录的 `.h`。

### 4.2 uniform 命名与填充

材质/实例里的 `constantshadervalues` 通过着色器注解映射：`uniform <type> <name>; // {"material":"m","default":…,"combo":"X"}`。采样器按名字识别 `g_Texture<N>`（slot N），并自动补 `g_Texture<N>Resolution = vec4(w,h,w,h)`。类型只支持 float/vec2-4/int/bool/mat4，标量向宽广播。

引擎侧 uniform（`SceneEffectRunner.engineValue`）：

- 常量：`g_Time`（秒 %3600）、`g_ModelViewProjectionMatrix`/`g_EffectTextureProjectionMatrix(+Inverse)`/`g_ModelMatrix`/`g_ViewProjectionMatrix` = 单位阵、`g_ParallaxPosition=(0.5,0.5)`、`g_Screen=(w,h,w/h)`、`g_Daytime`、`g_Alpha`/`g_Brightness`=1、`g_Color(+4)`=(1,1,1,1)。
- 随层位置变化：`g_EffectModelViewProjectionMatrix` = `effectMatrix(pose)`（把 -1..1 quad 映到该层的裁剪位置，配 `mul(position,M)` 语义）；`g_ModelViewProjectionMatrixInverse` = `pointerInverse(pose,w,h)`（指针反投影进层模型空间：像素、y 上、以层中心为原点）；`g_PointerPosition`/`Last`。

### 4.3 pass 与组合 pass

一"个"特效 = 一个 `group`，内含 ≤12 个 pass。多 pass 路由：`fbos[{name:"_rt_x",scale}]` 申报私有缓冲（≤8），`passes[i].target` 指定输出到哪个缓冲（缺省=本特效结果，最后一步必须回到层），`passes[i].bind[{index,name}]` 把纹理槽绑到 `previous`/私有缓冲/`_rt_FullFrameBuffer`/`_rt_imageLayerComposite_<objectId>_a`，`passes[i].command=="copy"` 为无着色器拷贝。

其余一律拒绝并记录原因：`passes[].conditions`、固定宽高 fbo、材质 `blending != normal`、`target` 未申报、引用未申报的 `_rt_`。纹理槽 ≤8，槽 0 恒为"上一步结果"，非 0 槽是 Bitmap 或引擎内置名（`util/white|black|noise|noflow|clouds_256`、`particle/halo_6`，`SceneEffectRunner.engine()` 现场合成）。TEX 的 ClampUVs 决定 `CLAMP_TO_EDGE` 还是 `REPEAT`。

### 4.4 iOS 复用可行性与风险

可行：翻译器是纯函数式 JS（`hlsl2glsl.js` 118 KB + 头表 62 KB + 预处理 18 KB），无 DOM/无 eval、无 Node 依赖，JSC 直接 `evaluateScript` 即可；产物是 ES 3.00，iOS 的 GLES 3 上下文可直接编译（`a_Position` 用 `glBindAttribLocation` 或显式布局）。

风险：① 它是**转换期**依赖——iOS 要么在导入/下载后于设备上转换（一次 30 s 超时/个特效，转换整包可能几分钟），要么把转换搬到服务端，否则只能放弃全部作者特效；② 翻译质量靠"编译通过 + 画面抽查"，`SceneEffectCorpusChecks` 那套 lint（版本头、`%` 修补、uniform 前置）必须一起移植；③ iOS GLES 驱动对 `mediump`/varying 数量更严（翻译器已把 `audioValue` 之类 varying 数组截到 24）；④ JSC 的 JIT 在大字符串正则上比 V8 慢，建议按「每个 unique shader 只翻一次并缓存到磁盘」设计，别每帧翻。

## 5. 脚本运行时

### 5.1 入口

资产 `scene-script-runtime.js`（437 行，纯 JS、无 import）：`wmInit(sceneJson) → {scripts,errors}`、`wmFrame(inputJson) → 变化集`。宿主 `SceneScripts` 每帧只做三件事：把触摸事件塞进队列、`user(options)` 收集作者属性变更、`frame(runtime,cursor,down)` 提交。

### 5.2 数据格式

`scripts.json` 输入 = `{width,height,properties{name:value},general{…标量},objects[{id,name,parent,origin[3],scale[3],angles[3],size[2],alpha,visible,solid,text,pointsize,color[3],font,horizontalalign,verticalalign,anchor,padding,maxrows,maxwidth,attachment,bound{field:prop},zoom,fov,kind,scripts{key:{source,properties{name:{value|user}}}}}]}`。

`wmFrame` 输入 = `{timeOfDay,runtime,frametime,down,cursor[x,y](场景像素 y 上),user{name:value},events[{type:"down"|"up"|"move",x,y,click?}]}`。
输出 = `{layers{id:[17]},texts{id:[text,pointsize,r,g,b]},camera[x,y,zoom](仅变化时),bloom[6](仅变化时),fx{id:{"fx.<effectId>.<pass>.<材质参数名>":[n]}},errors[]}`；`layers` 的 17 元组 = `[ox,oy,oz,sx,sy,sz,ax,ay,az,alpha,visibleFlag(-1=沿用保存值/1/0),playing(0/1),worldX,worldY,worldSX,worldSY,worldAngle]`。原生侧 `applyScript`：`s[9]`→alpha、`s[10]`→visible、`s[11]`→粒子 emitting、`s[12..16]`→粒子/层的世界变换（长度 <17 时退回局部值 + 转换期父链 `frame`）；`fx` 的键再映射回该 pass 的 uniform 名。

### 5.3 JS 侧 API 面（已实现部分）

`engine`：`runtime/frametime/timeOfDay/userProperties/canvasSize/screenResolution/shared/setTimeout/setInterval/clear*/registerAsset/registerAudioBuffers/isPortrait/isLandscape/isMobileDevice/isWallpaper/colorScheme`。

`thisScene`：`getLayer/getLayerByID/getLayerIndex/getLayerCount/enumerateLayers/createLayer/destroyLayer/sortLayer/getInitialLayerConfig/getCameraTransforms/setCameraTransforms` + `bloom*/clear*/camera*/fov` 等可读写字段。

`Layer`：`origin/scale/angles/alpha/visible/color/size/text/pointsize/font/alignment/zoom/fov/attachment/parallaxDepth`、`getParent/getChildren/worldOrigin/worldTransform/lookAt/setParent/contains`、`getAnimation/getTextureAnimation/getVideoTexture` 控制器桩、`play/stop/pause/emit`。另有 `input`、`shared`、`localStorage`、`WEMath/WEColor/WEVector`、`createScriptProperties()`、空 `console`。

作者模块的 ES `import` 被正则改写成 `__modules[...]`、`export` 被剥掉，再 `new Function('__modules','thisLayer','thisObject', code + return handlers)` 编译，导出 `init/update/cursorDown/cursorUp/cursorClick/cursorMove/cursorEnter/cursorLeave/applyUserProperties/destroy/resizeScreen` + `scriptProperties`。单个脚本异常累计 20 条进 `errors`、失败 >30 次后停跑该脚本；每脚本每帧一次 `update(wrap(property,current))`，返回值写回属性（`origin/scale/angles/color` 包成 Vec3、`alpha` 数值、`visible` 布尔、`fx.*` 进 `_fx`）。

### 5.4 隔离与超时

Android 用 `androidx.javascriptengine` 沙箱：每个场景一个 isolate，sandbox 进程级共享、按用户数引用计数；建连 20 s、注入/`wmInit` 30 s 超时；**渲染线程从不等待**——只取上一帧已完成的结果，且 15 ms 内不重复提交，pending 未完成就跳过本帧。iOS 对应做法：独立线程 + 独立 `JSContextGroup`，`evaluateScript` 在后台队列，帧循环只读"最近一次成功输出"；必须自带看门狗（JSC 公共 API 无执行时间上限，`JSContextGroupSetExecutionTimeLimit` 属私有头，App Store 有风险），策略是「提交计数 + 连续 N 次超时即永久停用该场景脚本，只看静态画面」，并把 `evaluateScript` 的异常吞掉、保留上一帧状态。

### 5.5 鼠标 → 触摸映射

触摸先 `SceneGeometry.sceneFromScreen(camera,W,H,sx,sy)` 反投影成场景坐标（像素、y 上），再作为 `event.worldPosition` 派发；`button` 恒 0（左键）。`move` 时对 `contains(point)` 的层派发 `cursorEnter/Move`，离开派发 `cursorLeave`；`down` 派发 `cursorDown`；`up` 派发 `cursorUp`，`click` 再派发 `cursorClick`，随后对所有 hover 层补 `cursorLeave`（手机无悬停）。特效侧的指针用 `g_PointerPosition`（0..1，y 下）+ `g_ModelViewProjectionMatrixInverse`；`finger` 类特效（X-ray）在无触摸时把指针推到 (-10,-10)，即"画外"。

## 6. 粒子 / 骨骼 / 文字 / 视频

### 6.1 粒子（`core/Particles` + `SceneParticles.spec`）

`Spec` 分组：

- 总量：`maxCount(≤2000)`、`startTime`、`additive`、`rope`、`followCursor`、`frames[][] + sequence + sequenceMultiplier`。
- 发射：`emitters[{sphere,rate,speedMin/Max,instantaneous,origin,distanceMin/Max,directions}]`。
- 初始化：`life/size/alpha/color/velocity` 的 min-max、`turbulentVelocity{turbulentSpeedMin/Max,scale,forward}`、`rotation/angular` min-max。
- 算子：`movement{gravity,drag}`、`alphaFade{fadeIn,fadeOut}`、`sizeChange{start,end,startValue,endValue}`、`oscillateAlpha/Size/Position(frequency*,scale*,mask)`、`turbulence{scale,speedMin/Max,timescale,mask}`、`attract{point,scale,threshold}`、`angularMovement{force,drag}`、`trail{length,maxlength}`。

实例 `instanceoverride` 的 `count/rate/speed/size/lifetime/alpha/colorn` 作为全局乘子叠加在上述参数上。

每帧 `advance(dt)`：dt 截到 ≤1/30 并分片；逐粒子 `age+=dt`（超 `life` 用尾元素覆盖删除）；`turbulence` 用两组正弦噪声给加速度；`attract` 朝点加速（阈值内）；`movement` 加 `gravity` 并按 `1-drag*dt` 阻尼；`x+=vx*dt`；`angularMovement` 更新 spin；发射按 `emitted += rate*dt` 累积到 1 才 spawn（`followCursor` 只在按下时发射）。

渲染 `vertices(transform, W,H, opacity, points,uvs,colors)`：每粒子两正交轴 `ax,ay,bx,by`（`trail` 时沿速度拉伸）；四角在局部空间 → `transform{ox,oy,sx,sy,rad}` 旋转缩放 → 归一化 `(wx/W, (H-wy)/H)`；颜色**预乘** `rgb*a`，`additive` 时 alpha 写 0（靠 `(ONE,ONE)` 相加）；帧表按 `age/life*n` 或纯随机 `phase` 取。`rope`：按出生时间排序，相邻粒子 `born` 差 ≤`3/rate` 才连成四边形带，UV 用 `1-age/life`。GPU 侧一次 `glDrawElements` 画完全部四边形（每粒子 2 三角）。

### 6.2 骨骼（`core/PuppetModel`）

变换是 2D 仿射 `{a,b,c,d,tx,ty}`：`x'=a·x+c·y+tx`，`y'=b·x+d·y+ty`。骨骼父级必须前序；`bindWorld[i] = bindWorld[parent]·bindLocal[i]`，`inverseBind = invert(bindWorld)`。剪辑：`MDLA0006` 内 `keys[bone] = [tx,ty,rz,sx,sy] × frames`，`fps∈(0,240]`，`tracks == 骨骼数`，含 x/y 旋转即整体判失败。

`pose(tracks,seconds)`：`frame = seconds*fps*rate`，`mode` 分 `single`（钳制）/`mirror`（往返）/其它（取模循环）；相邻关键帧线性插值，`rz *= rotationSign`；`additive` 轨道按"相对静止姿态的差分 × blend"累加，非 additive 则 `p += w*(v-p)`；最后逐骨骼合成 `local{a,b,c,d,tx,ty} = {c·sx, s·sx, -s·sy, c·sy, tx, ty}` 并累乘父链。`skin`：`skin[i] = world[i]·inverseBind[i]`，顶点 = Σ 四路权重 `w·(skin[bone]·(x,y,1))`。

入层坐标：`meshPoints[2v] = 0.5 + sx/puppetW`、`[2v+1] = 0.5 - sy/puppetH`（层内 0..1，y 下）；GPU 每帧只更新顶点缓冲，UV 与索引静态。挂点 `attachment(name, pose) = world[bone]·attachmentLocal`，返回 `(x, y, atan2(b,a))`。

### 6.3 文字（`SceneText`）

单位：`UNITS_PER_POINT = 25/6` 场景像素/磅。`em = clamp(pointsize*25/6, .1, 4096)`，行高 = `descent-ascent+leading`，块宽 = 最长行 advance，块高 = 行高 × 行数（`limitrows` 截到 `maxrows`；`limitwidth` 按词换行，单词超宽按字符 break）。位图比例 `scale = min(density, 2048/max(blockW,blockH))`。`opaquebackground` 时先铺背景色、文字用作者色；否则画白字、由层 `tint` 着色。重画判定只看 `value + pointsize`（`drawn` 键）；重画后按对齐保持锚定边：`x -= (nw-w)*shiftX`（left=0/right=1/center=0.5），`y` 同理 top/bottom/center。字体：包内 TTF/OTF（≤48 MB）直接用，`systemfont_*` 或缺失时按名字猜 serif/mono/sans + bold。iOS 用 CoreText 生成等价位图（`CTLineGetTypographicBounds` 替代 `measureText`，行高需按同一 ascender/descender/leading 定义对齐，否则框高会差几像素）。

### 6.4 视频层（`SceneVideo`）

转换期把视频纹理里的 MP4 原样以 STORED 方式写进输出 ZIP，记 `videoHeader`（本地头偏移）；读取时校验 ZIP 本地头（`0x04034b50`、method 0、名字与长度一致、数据 `+4` 为 `ftyp`），直接用「文件 + 偏移 + 长度」当数据源（重打包过则回落到缓存副本）。播放：静音、循环、随可见性/省电暂停；首帧位图作为解码前的占位。每来一帧 `updateTexImage` + `getTransformMatrix`，用一个 FBO 把外部纹理画进普通 2D 纹理（`uv = transform*(point.x, 1-point.y)` 保证正立、行序与 `GLUtils.texImage2D` 上传一致），之后层与特效都当图片采样。iOS 没有 `samplerExternalOES`：改成 `CVPixelBuffer` + `CVOpenGLESTextureCache`（BGRA）或 AVPlayerItemVideoOutput，首帧仍需保留占位位图。

## 7. 分级建议与最小可用顺序

### 7.1 分级

| 级别 | 内容 |
|---|---|
| **T1 必做** | PKG/ZIP 读取 + TEX 解码；`WallpaperMobileScene/1` 读取；图片层全套（变换/父子/镜像/alpha/tint/depth 视差/精灵帧）；`fit`/`cover`/camera/scroll 相机；纯色层；`compose`+`bounded`+`fullscreen`（不跑特效时也要正确）；文字层；粒子 sprite/trail/rope；`blend 0..32`；无特效场景的**完整**观感 |
| **T2 应有** | 作者特效（`weTranslateShader` + ping-pong/命名缓冲/`_rt_FullFrameBuffer`/`_rt_imageLayerComposite_*`）；bloom；X-ray（内置两图版本优先）；脚本（时钟/日期/开关/触摸交互）；视频层；骨骼 |
| **T3 砍** | 3D 模型层 `model`/`IModelLayer`（`fov/nearz/farz/ambientcolor/skylightcolor` 随之无用）；音频响应（`registerAudioBuffers` 恒零、sound 层、`spectrum`）；`usershortcut`；`createLayer` 运行期新建层（只服务脚本、不绘制）；非 normal 的 pass 混合与带 `conditions` 的 pass；固定宽高 `fbos`；多图 TEX 图集与旋转精灵帧；`cropoffset`；Steam 素材下载（`EngineAssets`，法务 + iOS 审核 + 无 depot 客户端）；`WeFilters`/`SceneDownload`/`SceneComposer`/`SceneReconversion`（工坊与记录簿，不属于渲染器） |

### 7.2 最小可用场景渲染器（文件级/函数级顺序）

1. `Scene/PackageReader.swift`：`readHeader()`（PKG 表）→ `readEntry()`（明文/LZ4 分块）→ `normalizePackage()`（`WallpaperPackage.normalize` 的 4 层扁平化）。验收：同一 PKG 在两端 `names()` 集合完全一致。
2. `Scene/TexDecoder.swift`：`decodeHeader()`、`pickMip(maxEdge:2048)`、`spriteFrames()`、`mp4Range()`；`Scene/SceneJSON.swift` 把 `wallpaper-mobile.json` 解成 `Scene{Layers[]}`（字段见 §1.5，全部 Optional）。
3. `GL/SceneRenderer.swift`：`drawFrame(scene,effects,camera,motion,w,h,seconds)`，先只支持 `group<0` 的图片层 + `mainProgram`（`VERTEX/FRAGMENT` 照抄，改为 ES 3.0 `in/out/texture()`）+ `glBlendFunc(ONE, ONE_MINUS_SRC_ALPHA)`。验收：与 `ScenePainter`（Canvas 参考实现）对同一场景出图做像素回归。
4. `GL/Camera.swift`：`CanvasCamera.frame` + `SceneGeometry.pose/onto/map/effectMatrix/pointerInverse`（纯数学，建议逐函数对拍）。
5. `GL/BlendProgram.swift`：`ApplyBlending` 头（从 `third_party/we-scene/render/renderer-glsl.js` 的 `WE_BLENDING_GLSL` 生成）+ backdrop 拷贝。
6. `GL/GroupBuffer.swift`：组合层语义（`SceneGpu.renderGroup()/drawGroup()/composites()`），实现 `compose/bounded/fullscreen/source`。这一步做完，**不带特效和脚本的场景已经 1:1**。
7. `Scene/TextLayer.swift`（CoreText 位图）+ `Scene/Particles.swift`（`Particles` 逐行移植，先 sprite/trail，后 rope）+ `GL/ParticleRenderer.swift`。
8. `GL/EffectRunner.swift`：`apply()/chain()/source()/run()/buffers()` + `uniform()`/`engineValue()`；配合 9 一起上。
9. `JS/ShaderTranslator.swift`：内嵌 `we-shader-translator.js`（用 `bundle_shader_translator.py` 的产物），`translate(vertex,fragment,combos,includes)`；转换结果缓存到 `Caches/shader/<hash>.glsl`。
10. `JS/ScriptHost.swift`：内嵌 `scene-script-runtime.js`，`wmInit/wmFrame` + 输出解析（§5.2）+ 15 ms 节流 + 看门狗；`SceneScripts.apply` 的 `applyScript/applyText/applyEffectValue/applyBloom/applyCamera` 一一对应到 Swift。
11. `Scene/Puppet.swift`（MDL 解析 + `pose/skin/attachment` + `animate()` 挂点跟随）、`Media/VideoLayer.swift`（CVPixelBuffer → 纹理）。
12. `GL/Bloom.swift`（§3.4 的 4 个 pass）→ 最后接 `xray` 与 `verify()` 冒烟检查（`ScenePainter.verify`：默认画面非全黑的像素占比 >1/10000）。

### 7.3 最大风险

1. **特效链**是移植量最大、最易"看起来能跑但结果不对"的部分：`readsFrame`/`readsComposite` 决定特效在合成中的**执行时机**，早了拿不到 backdrop、晚了覆盖顺序错；`bounded` 组合层的坐标映射（`onto()` 把层矩形映成整块缓冲）也必须逐位对齐。建议以 `SceneGpuChecks/SceneEffectCorpusChecks` 的用例做像素级对拍，而不是目测。
2. **脚本执行**不能阻塞帧循环，也不能无限跑：Android 靠"只取上一帧结果"天然免疫，iOS 必须显式实现同一策略 + 看门狗；否则一个死循环作者脚本就能让壁纸卡死。
3. **着色器翻译**是转换期单点依赖：JSC 里跑 30 s 超时、大字符串正则慢、驱动 varying/精度限制，任一环节失败就只剩"无特效"降级（Android 也正是这么降级的——`drop(name,reason)` 逐条记录）。iOS 若无法在设备上完成转换，T2 的作者特效就要重新评估。
4. **内存/Jetsam**：Android 的预算是 1/60 RAM，iOS 可用上限更低且无 swap；同一套"整体等比降采样、不丢图层"策略要重算系数，并把 `SceneBudget` 做成可配置，否则 4K 多图层场景会被系统杀掉而不是降质。
5. **视频路径**必须换实现（无 `samplerExternalOES`），且 ffmpeg/AVFoundation 对 10 bit 或非常规 profile 的表现与 `MediaPlayer` 不同，首帧占位与"解码前透明"行为要重做。