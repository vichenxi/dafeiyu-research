# 大肥鱼 · Dafeiyu Research

一只住在 macOS 桌面上的蓝色鲸鱼娘，也是为两周人机关系观察制作的研究原型。你可以让她自己散步、摸摸头、喂一口点心，或者坐下来聊几句。角色的性格写在独立的人格卡中，桌面动作和聊天共用 ALMA 模拟心境。

[下载 0.4 · Apple 芯片 Mac](https://github.com/vichenxi/dafeiyu-research/releases/download/v0.4/Dafeiyu-0.4-macOS-arm64.zip) · [发行说明](https://github.com/vichenxi/dafeiyu-research/releases/tag/v0.4)

![大肥鱼的桌面慢走与小跑](docs/desktop-gait.gif)

## 开始体验

适用于 Apple 芯片、macOS 15 或更高版本。解压后打开「大肥鱼.app」。菜单栏的「鲸」可以收起、叫回或退出桌宠。此试玩包使用本地临时签名，未经过 Apple 公证。

- **桌面陪伴**　大肥鱼在当前显示器的可用区域活动，转身、迈步、停下，走完两段后回到起点。可以随时暂停漫游。
- **对话**　右键大肥鱼，选择「和大肥鱼聊天」。在「接口设置」填写自己的 DeepSeek API 密钥并授权联网。服务会收到本条消息、最多六轮近期问答、角色设定和模拟状态。本机密钥存入 macOS 钥匙串，关闭对话窗口即清空本次聊天上下文。
- **研究记录**　试记默认关闭。开启后可在本机网页后台查看动作和事件之间的因果关系，并导出 CSV 或 JSON。对话元数据有独立开关，导出中不含聊天原文。参与者可以暂停或删除记录。两周指研究设计的观察时长，目前的验证使用模拟数据。

## 从源码构建

在装有 Swift 编译器和 Python 3 的 Mac 上，从仓库根目录执行：

```sh
bash research/build.sh "$PWD/build/大肥鱼.app"
```

运行 `swift test` 验证原生动作逻辑。应用构建完成后，以下两项测试会打开临时图形窗口，使用隔离的模拟档案：

```sh
build/大肥鱼.app/Contents/MacOS/DafeiyuResearch --smoke-test
build/大肥鱼.app/Contents/MacOS/DafeiyuResearch --chat-smoke-test
```

[实现与验证记录](research/README.md) · [人格与事件字段](research/人格与事件记录.md)

## 项目来源与署名

基于 [seawhilt/dafeiyu 的 macOS 实现](https://github.com/seawhilt/dafeiyu/tree/c38122adce7699e21912f4d77cde30b5d908b246) 改造。本仓库保留 0.4 研究版所用的原生源码、素材清单、动画帧和研究模块。移动方式参考[看山有伴](https://github.com/luochunyi0906/social-ai-pet)，对话与人格的分层参考 [YukiBot](https://github.com/vichenxi/Yuki_Bot)。

代码采用 [MIT 许可](LICENSE)。角色「溟月」由上善无形创作，角色美术限署名、非商业使用。动画素材来源及完整说明见[素材许可](ASSET_LICENSE.md)和[动画项目声明](assets/dsh-pet-LICENSE.txt)。
