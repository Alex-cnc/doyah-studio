# 应用图标资产（法斗 Doyah）

同一幅画在两套桌面环境里需要**两种容器**，这个目录负责把「Linux 那一半」备齐。
需求提出者 2026-09-24 问：「应用图标能用在 Linux 版吗？如果可以，看下这个文件有没有上传 GitHub，
我同步到 Linux 版本上去。」

**2026-10-08 统一默认图标**（人类主人：「设置这张图片为产品所有平台版本的默认图标」）：全平台改由
派单仓 `assets/product-icon/icon-1024.png` 母版**等比**重生 —— macOS 侧换源 + 重出 `.icns`，
Linux 侧八档 hicolor 同源重出。本目录四份资产的现状见下表。

**2026-10-09 底衬改正**（人类主人令 `T-20261008-056`：图标底衬 = **② 透明底**）：四份资产全部改由
派单仓 `assets/product-icon/icon-transparent-1024.png`（sha256 `b42a81f9…` · 1024² · RGBA · 四角 alpha=0）
母版**等比**重生 —— 两处 1024 逐字节副本、`.icns` 十档、hicolor 八档，**不再有米白圆底、也没有白角**。

## 目录里有什么

| 文件 | 平台 | 在 Git 里 | 说明 |
|---|---|---|---|
| `AppIcon-source.png` | 通用（源画） | ✅ 已提交 | **1024×1024 母版**（2026-10-09 起：派单仓 `assets/product-icon/icon-transparent-1024.png` 的**逐字节副本**，sha256 `b42a81f9…`；**透明底** —— 四角与四边中点读数 alpha=0，真 PNG / RGBA）。Linux 侧要出任何尺寸都从这份派生 |
| `AppIcon.icns` | 仅 macOS | ✅ 已提交 | Apple 专用容器（内部 10 档 16…1024，**由母版等比派生**；2026-10-09 起由透明底母版重出），装进 `.app` 供 Dock / 访达用。**Linux 桌面不认这个格式** |
| `AppIcon-1024.png` | macOS / 通用 | ✅ 已提交（走 `git add -f`；`.gitignore` 第 49 行仍排除该路径） | **= 母版逐字节副本**（与 `AppIcon-source.png` 同 sha256 `b42a81f9…`）。2026-10-08 统一图标后它**不再是**「824 内缩的 macOS 成品」；2026-10-09 起母版本身即透明底 |
| `icons/hicolor/**/doyahstudio.png` | 仅 Linux | ✅ 已提交 | 8 档尺寸（16/24/32/48/64/128/256/512），真 PNG，**由母版等比重生**（2026-10-09 透明底母版重出；`Scripts/make-linux-icons.sh` 默认源），直接可装进图标主题 |

## 菜单栏（状态项）图标 —— 2026-12-02 起

| 文件 | 说明 |
|---|---|
| `status-item-doyah.png` | 20×20 菜单栏模板图（法斗线稿，圆形） |
| `status-item-doyah@2x.png` | 40×40 同源 @2x |

**尺寸口径**（2026-12-02 人类主人：「法斗的大小再大一点，可以参考 QQ 的那个企鹅大小」）：
20pt，与菜单栏其它第三方图标视觉等大。此前 18pt 且母版四周留白未裁，看起来小一圈。

**为什么不是直接缩 `AppIcon-source.png`**：菜单栏图标是面板的一部分，系统图标统一是**单色**
（`isTemplate = true`，系统按深/浅色栏自动着色）。贴一张带米色底的彩色插画，在菜单栏上像缩略图而不是图标。
（人类主人 2026-12-02：「用这个法斗为圆形、只有白色线条的形象」。）

**为什么不做成细线稿**：试过 Sobel 边缘检测，20pt 下是一撮碎线，认不出是狗
（人类主人：「线条太多了，压根看不清是一个法斗」）。最终用**剪影 + 挖空五官**：
轮廓来自母版本身（所以一定像法斗），五官（眼 / 鼻）挖空，20pt 下靠明暗对比就认得出。

**怎么重生**（不要手改这两张）：

```bash
swift Scripts/make-status-icon.swift App/Resources/AppIcon-source.png App/Resources 20 1 120
#                                                          源图                     目录 尺寸 圆? 挖洞阈值
```

生成方式 = 暗像素包围盒 → **按头部中心取景**（母版是「头 + 前爪」，取上方 68% 处、宽度 1.12 倍）→
**行 / 列扫描填充**得实心剪影（不能用 flood fill：背景米色与狗身奶油亮度只差几个点，会穿进脸里）
→ 深色五官挖空 → 垂直居中偏上 5% → 圆形遮罩。

三个参数都是拿观感换出来的，别随手改：

- **挖洞阈值 120**：这是法斗的「扁鼻 + 嘴周下垂」负空间。收到 90 只剩两个小点，脸是一块鼓实的白，
  读作猪/熊（人类主人 2026-12-02：「脸鼓起来之后看上去不像法斗」）。
- **圆形遮罩开（第 4 参数 `1`）**：关掉虽然耳朵更完整，但整块轮廓散开、更像猪头。
- **取景 68%**：62% 会把耳朵尖切掉（只剩两个圆疙瘩），74% 又把下巴/前胸拖进来。

**历史失败点**（别再试）：细线稿（Sobel）→ 20pt 是碎线；手绘极简脸五版 → 读作猫/熊；
手工挖五官（宽椭圆鼻 + 八字嘴 + 额纹 + 颊线）→ 越画越乱，不如母版的负空间准。
`Scripts/build-app.sh` 里**点名拷贝**这两张，缺任一张直接出包失败（`App/Resources` 被 SwiftPM exclude）。

## 为什么不能直接把 `.icns` 拷到 Linux

macOS 的应用图标是 `.icns`（Apple 专用容器，内部按尺寸分档存放 16…1024 的位图），GNOME / KDE / XFCE
找图标时**只看** `hicolor/<N>x<N>/apps/` 下的 PNG 或矢量图。把 `.icns` 放进
`~/.local/share/icons/` 的结果是：桌面拿不到图标，回退成一个默认方块 —— 不报错，但也没效果。
另外 macOS 侧过去那版成品图标按系统观感做了 10% 留白 + 圆角（2026-10-08 统一图标后**母版是米白圆底 + 白角、无留白**；2026-10-09 起**母版换成透明底**），Linux 侧通常要**方形全出血**，
由桌面环境自己决定要不要加形状；所以这里是从源画重新出，不是从 `.icns` 转换。

## 在 Linux 上安装

用户级（无需 root，重建图标缓存即可生效）：

```bash
# 把 hicolor 目录整体拷进用户的图标主题目录
cp -R App/Resources/icons/hicolor ~/.local/share/icons/
gtk-update-icon-cache -f -t ~/.local/share/icons/hicolor 2>/dev/null || true
```

系统级则拷到 `/usr/share/icons/`（多数发行包会把这份资产直接装到那里）。

`.desktop` 里按名字引用，**不需要写绝对路径**：

```ini
[Desktop Entry]
Type=Application
Name=DoyahStudio
Exec=/path/to/doyahstudio
Icon=doyahstudio
Categories=Development;Database;
```

`Icon=` 的值必须与本目录里的文件名（`doyahstudio.png`）以及
`Scripts/make-linux-icons.sh --name` 一致；Linux 侧若已定了别的应用 id，改名字更省事 ——
把 PNG 改名、或重跑脚本时加 `--name <新名字>`。

## 重新生成

两个平台都能跑同一个脚本（优先 ImageMagick，macOS 上退回系统自带 `sips`）：

```bash
./Scripts/make-linux-icons.sh                        # 默认 8 档到 App/Resources/icons/hicolor
./Scripts/make-linux-icons.sh --sizes 16,32,512      # 只要几档
./Scripts/make-linux-icons.sh --name doyahstudio     # 换名字
```

脚本对每个产物按 **PNG 魔数 + IHDR 宽高**逐个核对（不信缩放工具自己的说法），
实测重跑产物逐字节一致（不会每次改一点、在 diff 里制造噪音）。

不用脚本的话，Linux 侧一行 ImageMagick 也能出：

```bash
for s in 16 24 32 48 64 128 256 512; do
  mkdir -p ~/.local/share/icons/hicolor/${s}x${s}/apps
  convert App/Resources/AppIcon-source.png -resize ${s}x${s} \
    ~/.local/share/icons/hicolor/${s}x${s}/apps/doyahstudio.png
done
```

## 两个已登记的坑

1. ~~**`AppIcon-source.png` 的实际内容是 JPEG**（JFIF，后缀却是 `.png`）~~ —— **2026-10-08 统一图标后
   此坑已消失**：现源画是货真价实的 PNG（`sips -g format` ⇒ `png`）。留档的原因：
   Linux 侧若还按「源画是 JPEG」的旧认知留着校验分支，可以去掉那一支了。
   （2026-10-09 起母版换成**透明底**：`sips -g hasAlpha` ⇒ `yes`，`Image.mode` ⇒ `RGBA` —— 早先那版
   是 RGB、无 alpha 通道，若哪处代码/校验按「无 alpha」假设写的，同样要跟版。）
2. **图标名与 `.desktop` 的 `Icon=` 必须一致**，否则同样是"装了但看不见"——排查时先跑
   `gtk-update-icon-cache`，再看 `Icon=` 是否拼错。

平台差异本身已登记在 `Docs/Doyah产品需求规格说明书.md` §10.9（P-08 打包与分发）：跨平台必须一致的是
**同一品牌图形与同一个图标名**，允许不同的是**容器格式与尺寸集**。

## 直接交给 Linux 侧助手照做（可以整段照抄）

> 图标资产在 `App/Resources/icons/`，请这样处理：
>
> 1. 用 `AppIcon-source.png`（1024×1024 母版，2026-10-08 起）**向下**缩放，生成 freedesktop 尺寸集：
>    `hicolor/<N>x<N>/apps/<应用名>.png`，N 取 16 / 24 / 32 / 48 / 64 / 128 / 256 / 512；
>    `<应用名>` 必须与 `.desktop` 里的 `Icon=` 一致。
> 2. **不要**用 `AppIcon.icns`（Apple 专用容器，Linux 桌面不认）。`AppIcon-1024.png` 现在与源画
>    **逐字节相同**（同一张图），用哪个都一样（它 2026-10-08 前是 macOS 观感成品，现已作废）。
> 3. **不要把小图放大** —— 放大只会糊。需要更多尺寸，一律从 1024 的母版重出。
> 4. 源画现为**真 PNG**（2026-10-08 前它是 JPEG 套 `.png` 后缀，该坑随统一图标消失）。
> 5. 生成完**逐个断言产物的实际宽高**等于目标尺寸（别只看命令退出码）。
> 6. 仓库里其实已经生成好八档（`App/Resources/icons/hicolor/`）。尺寸与名字都合适的话，
>    直接 `cp -R App/Resources/icons/hicolor ~/.local/share/icons/` 最省事 —— 自己重出会用到
>    另一种重采样器，像素不会与仓库里的逐字节相同（**观感无差别，不必强求一致**）。
>
> 一个已知的天花板：16 / 24 这两档是"照片式缩放"的必然结果，小尺寸下细节会糊成一团。
> 想要真正锐利的 16px，得请人重画一版简化的图形（本仓没有矢量源，也没有设计稿）。

