# MeloX Release Notes / MeloX 更新日志

## iOS + Apple Watch

### 简体中文

- 增加了歌曲和专辑的 🅴 标志，方便在搜索、曲目列表和播放页区分露骨内容版本
- 修复了网易云音乐登录二维码失效的问题
- 修复了歌曲播放结束或切歌后，听歌时长未正确上报到网易云音乐的问题
- 修复了自上传且未匹配网易云曲库的网盘歌曲无法显示内嵌歌词的问题
- 修复了大歌单随机播放容易重复开场的问题。网易云歌曲按云端顺序播放，起点会避开最近听过的歌曲，收藏歌曲页也可直接随机播放
- 优化了 MelismaKit 歌词的排版和滚动效果，长按歌词可直接分享选中的句子（感谢 @kmgcc）
- 增加了仅含 iPhone 和 iPad 应用的 IPA，可在 CI 构建和 GitHub Release 中与含 Apple Watch 应用的版本按需选择
- 增加了网易云音乐扫码和短信验证码登录，可切换到官方网页继续登录
- 增加了首页、音乐库和底部标签栏的独立显示开关与排序，同一页面可在多处显示，首页的推荐也可隐藏或移动
- 增加了歌单、排行榜和专辑曲目列表的封面展示，封面与序号并排显示，可在通用设置中关闭
- 增加了锁屏全屏封面，可在系统播放设置中开启。支持网易云动态封面，没有动态素材时显示静态封面（感谢 @Hurt-In-Dream）
- 增加了锁屏和控制中心的歌曲收藏按钮，可收藏或取消收藏当前播放的网易云歌曲
- 通过系统控制中心连接 AirPlay 设备时，歌词会按系统报告的输出延迟自动对齐
- 增加了对第三方开源歌词库 MelismaKit 的支持，可在歌词外观设置中启用。支持逐字高亮、暂停时查看歌词，以及点按跳转时的逐行跟随动画。开启歌词模糊时，自动换行会同时虚化上一句的原文和翻译
- 增加了播放器外观中的背景渲染画质选项，可在自动、高、标准和低之间选择以平衡观感与续航
- 修复了 iPad 播放器歌词栏边缘裁掉间奏圆点和逐字高亮的问题
- 修复了 iPad 常规宽度下从侧栏或顶部标签打开搜索时页面空白的问题
- 修复了 iPad 底部迷你播放器在旋转屏幕或调整窗口大小时，歌曲可能从头播放的问题
- 修复了私人漫游只播放首批歌曲的问题。播放到队尾或向下浏览队列时会继续获取推荐
- 修复了逐字强调时歌词字体容易抖动，以及点按歌词跳转时有时缺少相邻歌词依次跟随动画的问题
- 优化了歌词滚动与换行动效的流畅度，减少进度同步和逐帧渲染带来的卡顿
- 优化了 Apple Music、流光和模糊封面背景的性能与功耗，预烘焙背景模糊并按系统电量与温控自动调整渲染负载

### English

- Added an 🅴 badge to distinguish explicit songs and albums in search results, track lists and the player
- Fixed invalid QR codes when signing in to NetEase Cloud Music
- Fixed listening time reporting to NetEase Cloud Music when a track finishes or is skipped
- Fixed missing embedded lyrics for Cloud Drive uploads without a matching NetEase catalog track
- Fixed repetitive openings when shuffling large playlists. NetEase tracks follow the cloud order, starting past recently played songs. Shuffle is also available in Liked Songs
- Improved MelismaKit lyrics layout and scrolling. Touch and hold a line to share it (thanks to @kmgcc)
- Added an iPhone and iPad only IPA to CI builds and GitHub Releases alongside the IPA that includes the Apple Watch app
- Added QR code and SMS sign-in for NetEase Cloud Music, with the official website available as an alternative
- Added independent visibility and ordering for pages in Home, Library, and the tab bar. Pages can appear in multiple locations, and For You can be moved or hidden on Home
- Added artwork alongside track numbers in playlists, charts, and albums, with an option to hide it in General settings
- Added optional full-screen Lock Screen artwork with animated NetEase covers and a static fallback (thanks to @Hurt-In-Dream)
- Added a Lock Screen and Control Center button to favorite or unfavorite the current NetEase song
- Automatically compensates for AirPlay output latency to keep lyrics in sync when connected through Control Center
- Added the third-party open-source MelismaKit renderer in Lyrics Appearance, with word-by-word highlighting, lyrics visible while paused, and cascading line motion when tapping a lyric. With lyric blur enabled, the previous line and its translation blur together as playback moves on
- Added a Background Render Quality option in Player Appearance (Automatic, High, Standard, Low) to balance visual detail and battery life
- Fixed clipped interlude dots and word highlights at the edge of the iPad lyrics panel
- Fixed a blank Search page when opened from the sidebar or top tab bar on iPad
- Fixed songs sometimes restarting when rotating an iPad or resizing its window with the mini player visible
- Fixed Personal FM stopping after its first batch. Playing to the end or scrolling down the queue fetches more recommendations
- Fixed text jitter during word-by-word emphasis and cases where tapping a lyric to seek skipped the cascading follow animation
- Improved lyrics scrolling and animation smoothness with steadier playback timing and lighter per-frame rendering
- Improved performance and power efficiency for Apple Music, Flowing Light, and Blurred Artwork backgrounds with pre-baked blur, bounded GPU rendering, and adaptive frame rates

## macOS

### 简体中文

- 增加了 AirPods 系统空间音频支持，可在 macOS 中选择固定或头部跟踪模式（感谢 @zeyugao）
- 增加了本地音乐库，可按歌手、专辑或歌曲浏览封面墙和列表，扫描 FLAC 等音乐文件，管理收藏、评分、普通歌单和智能歌单，并读取内嵌歌词与同名歌词文件（感谢 @Ultraw）
- 增加了歌曲和专辑的 🅴 标志，方便在搜索、曲目列表和播放页区分露骨内容版本
- 修复了切换栏目时标题栏的侧边栏按钮短暂闪烁的问题（感谢 @zeyugao）
- 修复了网易云音乐登录二维码失效的问题
- 修复了歌曲播放结束或切歌后，听歌时长未正确上报到网易云音乐的问题
- 修复了自上传且未匹配网易云曲库的网盘歌曲无法显示内嵌歌词的问题
- 修复了大歌单随机播放容易重复开场的问题。网易云歌曲按云端顺序播放，起点会避开最近听过的歌曲，收藏歌曲页也可直接随机播放
- 更新了 MelismaKit 歌词渲染库，与 iOS 共用同一版本（感谢 @kmgcc）
- 默认开启 MelismaKit 歌词渲染，保留已保存的开关设置
- 优化了隐藏或最小化主窗口后的内存占用，释放曲库列表和封面缓存，后台继续播放并保存播放统计（感谢 @Ultraw）

### English

- Added support for Spatial Audio on AirPods, with Fixed and Head Tracked modes available in macOS (thanks to @zeyugao)
- Added a local library with artist, album and song grids and lists, FLAC scanning, favorites, ratings, regular and smart playlists, and support for embedded and sidecar lyrics (thanks to @Ultraw)
- Added an 🅴 badge to distinguish explicit songs and albums in search results, track lists and the player
- Fixed the sidebar button briefly flashing in the title bar when switching sections (thanks to @zeyugao)
- Fixed invalid QR codes when signing in to NetEase Cloud Music
- Fixed listening time reporting to NetEase Cloud Music when a track finishes or is skipped
- Fixed missing embedded lyrics for Cloud Drive uploads without a matching NetEase catalog track
- Fixed repetitive openings when shuffling large playlists. NetEase tracks follow the cloud order, starting past recently played songs. Shuffle is also available in Liked Songs
- Updated the MelismaKit lyrics renderer to the version shared with iOS (thanks to @kmgcc)
- MelismaKit is now enabled by default. Your saved preference is preserved
- Reduced memory use when the main window is hidden or minimized by releasing library views and artwork caches while playback and listening statistics continue (thanks to @Ultraw)
