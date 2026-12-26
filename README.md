# 知识精灵大冒险（iOS 壳）

《知识精灵大冒险 2.8》的 iOS WKWebView 壳移植。游戏本体是纯静态
HTML5 网页游戏（作者：抖音 ZUOYOUBF @伴你佐佑，原创免费分享·禁倒卖），
源站 http://47.105.55.25/game2/ 。

## 结构

- `KnowledgeElf/App/` — Swift 壳：
  - `ViewController.swift`：全屏 WKWebView、缩放锁定（注入脚本 +
    原生手势/缩放锁定）、blob 下载桥（题库导出走系统分享面板）。
  - `LocalServer.swift`：只绑 127.0.0.1 随机端口的本地 HTTP
    服务器（Network 框架 NWListener），把打包进 bundle 的游戏
    目录原样伺服。这样游戏的 `fetch('data/questions.json')`、
    语音 MP3 的 fetch 解码、localStorage 存档都与原站行为一致，
    完全离线。服务器起不来时回退到直接 loadFileURL（游戏自带
    default-bank.js 备用题库）。
  - 存档用默认持久化 WKWebsiteDataStore，杀掉重开不丢。
- `KnowledgeElf/Resources/game/` — **不进仓库**。构建时由
  `scripts/fetch_game.sh` 从源站现拉全量游戏（index/css/21 个
  js/data/1047 个语音 MP3），并硬校验：题库 JSON 可解析且恰好
  2608 题、音频恰好 1047 个且无空文件，校验不过构建直接失败。
  拉取后还打三组守卫式补丁（锚点命中数不对同样失败）：拆粉丝
  暗号锁（#2）、模拟器式一体十字键（容器级指针处理、按住滑动
  换向，#3）、横屏布局 CSS 追加块（#3 起：field 模式覆盖层；
  #4 扩充：横屏开始界面等高适配——原 #intro 纵列约 100vh、
  横屏上下溢出被切；另把横屏战斗/答题的控制台宽度收窄，
  修其纵列总高溢出；#5 重做横屏 field 布局：#3/#4 把控制台
  放宽到 142vh 后 26vh 十字键和右侧菜单只能压上舞台、纵列
  约 104.7vh 还切掉底部字幕条，改为控制台全宽、舞台收窄到
  114vh 宽（68.4vh 高）居中，按键落在舞台两侧天空空地，
  纵列总高约 88vh；#6 再重做横屏 field：实机像素实测查明
  #5 的覆盖层包含块落在 #console 上（底边在页面 99%），而在
  流内的字幕条居中后底边只到约 93% 且 z-index 20 盖住覆盖层
  (6)，黑条压住十字键下臂和 A 键下半，看着像被切——改为
  #console 在 field 横屏时变 static 无变换，覆盖层一律锚定
  #game（视口）：舞台全屏（#stage 保持 480/288 精确盒居中，
  点按移动坐标不偏），header 变顶部细条覆盖层，字幕条变底部
  中央细条覆盖层（缩字号、避开左右下角），十字键/A 键/菜单
  回到四角覆盖层、半透明、完整落在屏内）。
- `KnowledgeElf/Resources/icon-1024.png.b64` — 图标的 base64 文本
  副本（像素精灵绿底图，1024×1024），CI 用 `scripts/make_icon.sh`
  还原成 PNG。

## 构建

GitHub Actions（`.github/workflows/build-ipa.yml`，macos-latest）：
拉游戏 → 还原图标 → xcodebuild 无签 Release → 打包
`KnowledgeElf.ipa` 为 artifact。Joe 用 SideStore/LiveContainer
自签安装。

- 显示名：知识精灵大冒险
- Bundle ID：com.joexuyi.knowledgeelf
- 版本：1.0.6 (7)
- 游戏版本：2.8（源站页面标题《知识精灵大冒险 2.8 · @伴你佐佑
  原创共创版》；2026-12-26 监测发现更新：2.5 进度搬家/每周限定
  精灵、2.6 大地图+小地图、2.7 八岛放大+农场/钓鱼+新题型、2.8
  望云山+帆船钓鱼/漂流瓶/宝箱+横屏按钮遮挡修复；题库 2608 题与
  1047 个音频与 2.4 版完全一致，解锁/十字键/CSS 三组补丁锚点在
  2.8 源码中逐个复验仍各命中一次，本地全量拉取+补丁试跑通过）

## 待真机验证

打开是否正常、选精灵进地图、答题朗读出声、杀掉 App 重开存档
是否还在、横竖屏切换显示。
