# 资产时光机 · iPhone 商店素材 · 1.15（254）

简体中文、美国英语各 8 张，顺序为总览、记录、历史、日历与结余、财务自由、等值黄金、策略回测、隐藏金额。首尾使用同一首页的浅色和深色状态，第三、六张用同一时间范围展示两种查看方式。

- `posters/{zh-Hans,en-US}/` 存放各语言按顺序编号的 1320 × 2868 像素 RGB PNG。
- `overview-*.jpg` 是整套预览图，`metadata.json` 是商店文案草稿。构建标识来自 254 的本地发布回执。
- `raw/` 是本次排版用到的模拟器截图。屏幕内容只做裁切、缩放和排版。纸张背景由内置 image_gen 生成，提示词见 `image-prompt.md`。
- 项目旧版 `refresh_ios_store.rb` 绑定 1.14 和每种语言五张截图。本目录只提供本地素材，不调用该脚本或更改 App Store Connect。

## 数据和画面

应用源码为 `f9dfe8b9`，iPhone 17 Pro Max 模拟器，iOS 26.5。两台设备均使用 `marketing/make_store_fixture.py` 生成的 365 天演示记录，结束日期改为 2026-12-15。月开销 3000 元，月薪 10000 元，通胀率 2%，年化收益率假设 4%。第 5 张是示例参数与对应测算，第 7 张展示回测设置。

| 海报 | 原始截图 | 构建 |
|---|---|---|
| 01、08 | home、privacy | Debug |
| 02 | records | Debug |
| 03、06 | calendar、gold | Debug |
| 04 | scroll | Release |
| 05 | params、freedom | Release、Debug |
| 07 | strategy | Release |

## 重新排版

在 macOS 上从本目录运行以下命令。生成器会读取此处的原始素材，重建海报与总览，校验格式、顺序、文案长度和摘要，再生成只包含 16 张海报的 ZIP。

```sh
out="$(mktemp -d)"
swiftc -O "$PWD/render.swift" -o "$out/render"
"$out/render"
python3 package.py
```

清单位于 `manifest.json`，压缩包位于仓库下的 `build/AssetTimeMachine-1.15-254-AppStore.zip`。
