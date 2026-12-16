# 吉祥物素材与创作档案

现行 [MemoCard UI 吉祥物预览](http://127.0.0.1:5182/mascots.html) 展示 38 个实例，使用 36 对方向／反应图集。两项便笺渐隐变体复用原图。预览目录 `apps/ui/mascot-fixtures` 的 `catalog.ts` 静态引用 73 张 WebP，互动组件另引用道具、手势、表情和情绪符号等图集，许可证保留在同目录。

## 人物角色

| 角色 | 中文名 | 英文名 | 人物印象 |
| --- | --- | --- | --- |
| 男设计师 | 阿迪 | Devin | 聪明、有趣、有创造力 |
| 短发女生 | 米娅 | Mia | 精致、优雅、有亲和力 |
| 长发女生 | 可可 | Coco | 开朗、时尚、热爱生活 |
| 健身男孩 | 大麦 | Max | 活力十足、积极阳光 |
| 摄影女孩 | 琪琪 | Kiki | 好奇、俏皮、喜欢探索 |
| 耳机男孩 | 阿凯 | Kai | 随性、有点酷 |
| 眼镜女孩 | 桃桃 | Momo | 温暖、可爱、治愈 |

## 文件归属

| 目录 | 内容 | 是否进入运行时 |
| --- | --- | --- |
| `characters/` | 原始参考、生成图、对齐帧、构建脚本和设计过程记录 | 否 |
| `history/runtime-sheets/` | 19 张早期迭代图集及原许可证 | 否 |
| `../../apps/ui/mascot-fixtures/` | 方向、反应、表演和符号图集、catalog 与许可证 | 由新版 Preview 显式导入 |

创作资料与历史图集从退役入口迁出时保留原始二进制字节。子目录中的旧验证记录仅说明当时检查结果，不代表当前全设备覆盖。原型说明另存于 `design/prototypes/`；不保留旧版运行页面或服务。

## 重建

从仓库根目录使用已有的 `build/mascot-tools/bin/python` 环境运行对应脚本。脚本依赖 Pillow、NumPy 和 SciPy，不自动安装依赖，也不自动生成缺失的原始图像。

- `characters/memocard-primary/build.py`、`memocard-final/build.py`、`memocard-final-black-pen/build.py`、`memocard-idea/build.py` 将现行图集写入 `apps/ui/mascot-fixtures`。
- 阿凯、桃桃、大麦和琪琪的头像使用 `bash design/mascots/characters/pack-portraits.sh` 单独重建，需要 ImageMagick 7。各自的 `front.png` 导出为同目录的 512 × 512 透明图标 `portrait.png`。互动版从原始全身 PNG 图集按脚底位置对齐，保留头部、手势和渐隐肩部，生成 8 张 `*-portrait-*.webp`，每帧 360 × 360，预览尺寸 180 × 180。
- 可可（`memocard-jianwei-breeze`）以 `expressions/d-lively-ivory.png` 的迎风造型为准。头像使用单独绘制的 `portrait-directions.png` 和 `portrait-reactions.png`。同一头像脚本按丝巾结对齐并渐隐肩部，输出两张 WebP，保留原始高清 `portrait.png`。
- [可可新版头像](characters/memocard-coco/)以 `portrait-candidate-v2.png` 为正面帧。用 `pack-portraits.sh` 按丝巾结对齐并重建方向、反应、手势、表情和微风五张图集。每点击一次依次轮换拍照、喝冰果茶、手势取景、发现惊喜、比耶、双手比心和打瞌睡。正面待机时随机迎风闭眼、整理长发、喝冰果茶或打瞌睡，不改变点击顺序。
- [米娅新版头像](characters/memocard-mia/)沿用可可的胸像裁切和底部渐隐。用 `pack-portraits.sh` 重建四张图集，正面取自反应图集中排右侧。每点击一次切换到下一个动作，按拍照、喝咖啡、思考与灵感、歪头比耶、害羞比心和打瞌睡的顺序循环，漫画情绪符号与阿迪共用。正面待机时随机喝咖啡、思考、拨头发或打瞌睡，避开最近两次待机动作。点击间隔和待机动作都不影响轮换顺序。
- 米娅（`memocard-yubai`）27 岁，从事酒店管理，喜欢咖啡和摄影。两版都以定稿 `portrait.png` 为造型参考，`front.png` 保留全身立绘。头像用定稿作为正面帧，按金色吊坠对齐并渐隐肩部。全身按鞋底对齐，正面帧取自 `reactions.png` 中排右侧的睁眼姿态。两版在正面停留时用反应图集中排的半闭眼和闭眼帧眨眼。单击头像时播放 `portrait-reactions.png` 中的单眼眨眼动作，旧版 `wink.png` 仅作存档。单击全身时依次取 `camera.png` 的胸前、下巴和取景姿态，再放下相机。播放时序见 `mascot-preview.css`。
- [阿迪 V3 头像](characters/memocard-devin-v3/)使用独立的九方向、视线、半闭眼及闭眼图集，点击轮换 12 组完整动作。原版头像和全身继续保留在页面供对比。
- [阿迪原版](characters/memocard-zhixing/README.md)的[头像](characters/memocard-devin/)由 `pack-portraits.sh` 重建，保留限时连点。全身版由 `pack-companions.py` 重建。[上一版头像源图](characters/memocard-devin-v2/)保留供对照。
- [阿迪 V2 头像与全身（已撤下展示）](characters/memocard-devin-studio/)用 `bash design/mascots/characters/memocard-devin-studio/pack.sh` 重建 19 张 WebP。头像统一肩部渐隐，全身按鞋底对齐。正面和眨眼结束共用反应图集中排右侧的放松表情。两版沿用米娅的整帧播放器，动作顺序及停留时间见 `apps/ui/ui/preview/devinClips.ts`。各自点击轮换 12 组，正面待机随机播放并避开最近两组，待机不改变点击顺序。
- `characters/pack-companions.py` 从各角色目录的 `directions.png` 和 `reactions.png` 重建 30 张 WebP，另从阿迪的 `moments.png`、`sketch.png`、`emotions.png` 和 `beats.png` 构建四张表演图集。墨团、咔咔、慢慢分别以便笺、落地脚和蜗牛腹足定位。秋尾（`memocard-fox`）、白羽（`memocard-owl`）、青灯（`memocard-lamp`）分别以卷尾、笔记本和灯座定位。回车（`memocard-typewriter`）、留影（`memocard-camera`）、阿凯（`memocard-qingye`）、桃桃（`memocard-xiaoman`）、大麦（`memocard-atuo`）、琪琪（`memocard-xiaojing`）、可可（`memocard-jianwei-breeze`）、米娅（`memocard-yubai`）和阿迪（`memocard-zhixing`）按双脚中心和脚底基线对齐。
- Primary 的历史 coffee-swapped 参考图从 `history/runtime-sheets` 读取；输出仍为现行 Primary 图集。
- 其他历史构建脚本只向 `history/runtime-sheets` 输出，不覆盖现行目录。`pack-thin-directions.py` 仍需事先生成 `build/mascot-thin` 中的输入图集。
- 仅做源图预处理的 `prepare.py` 继续把结果写入自身源资料目录。部分探索分支只保存了参考图；重建前需先补齐其记录中所需的 raw 图像。

例如：

```sh
build/mascot-tools/bin/python design/mascots/characters/memocard-primary/build.py
build/mascot-tools/bin/python design/mascots/characters/memocard-final-black-pen/build.py
build/mascot-tools/bin/python design/mascots/characters/pack-companions.py
```

这些重建命令会更新源目录中的对齐帧和目标 WebP，属于有意的素材变更；仅审查或迁移目录时无需运行。
