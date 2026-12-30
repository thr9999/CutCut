# CutCut

<img src="图标大图.png" width="128" alt="CutCut">

A small Mac app for breaking a film down shot by shot: cut it into shots, describe each one, group the shots into scenes and acts, export the table.

一个 Mac 上的拉片小软件：把片子切成镜头，给每个镜头写描述，把镜头归成场和幕，最后导出表格。

### [⬇ Download CutCut 2.1 for Mac · 下载 CutCut 2.1](https://github.com/thr9999/CutCut/releases/download/v2.1/CutCut-2.1.zip)

[All versions · 所有版本](https://github.com/thr9999/CutCut/releases)

## Download · 下载

Get the latest `CutCut-x.x.zip` from **[Releases](https://github.com/thr9999/CutCut/releases/latest)** (under *Assets*), unzip it, and move `CutCut.app` wherever you like.

- macOS 14 or later, Apple silicon and Intel.
- The app is not notarized by Apple, so the first launch is blocked. Open **System Settings → Privacy & Security**, scroll down to CutCut and click **Open Anyway**.

在 **[Releases](https://github.com/thr9999/CutCut/releases/latest)** 页的 Assets 里下载最新的 `CutCut-x.x.zip`，解压，把 `CutCut.app` 放到你喜欢的位置。

- 需要 macOS 14 或更新，Apple 芯片和 Intel 都能用。
- 软件没有经过苹果公证，第一次打开会被拦住。打开「系统设置 → 隐私与安全性」，往下找到 CutCut，点「仍要打开」。

## One film, one folder, one repository · 一部片子，一个文件夹，一个仓库

A film lives in its own **work folder**, and that folder syncs to its own Git repository (GitHub or any other).

1. Make an empty folder and put the film's video in it (mp4 or mov).
2. Create an empty repository for this film.
3. Drop the folder into CutCut (or ⌘O) and paste the repository's address.

CutCut sets the project up only when all three are there — a video, git, a remote repository — and says which one is missing if not. Only the project file (`工程.json`: cuts, notes, scenes) is uploaded; the video never leaves your Mac.

Each time a work folder is opened, CutCut first checks the remote repository for new commits and syncs them down before you carry on. On a second Mac: same video in an empty folder, same repository address.

一部片子有自己的**工作目录**，这个文件夹同步到它自己的 Git 仓库（GitHub 或者别的）。

1. 建一个空文件夹，把这部片子的影片放进去（mp4 或 mov）。
2. 给这部片子建一个空的仓库。
3. 把文件夹拖进 CutCut（或者 ⌘O），贴上仓库的地址。

影片、git、远程仓库三样都齐了才会建立项目，缺哪样会明说。上传的只有工程文件（`工程.json`：切点、标记、分场），影片不会离开你的电脑。

每次打开工作目录，先看远程仓库有没有新的提交，有就先同步下来再接着做。换一台电脑：空文件夹里放同一个影片，填同一个仓库地址。

## How cuts work · 刀的规矩

A cut has a direction. `[` sits before a frame and opens a shot; `]` sits after a frame and closes it.

- `[ … ]` is a shot · 是一个镜头
- `] … [` is a gap (transition, black) · 是间隔（转场、黑场）
- `[ one frame ]` is a single frame, not a shot · 只框住一帧是独立帧，不算镜头
- A cut with no partner yet is red · 还没配上另一把的刀是红色的

刀有朝向。`[` 落在一帧前面，开一个镜头；`]` 落在一帧后面，收一个镜头。

## When it changes within a shot · 镜头里变了

Size, angle and movement are picked from a fixed list — no typing. When one of them changes inside a shot (someone walks up to the camera and a full shot becomes a close-up; the camera holds, then pans), click the `→` at the end of the row and then what it becomes. It is stored and exported as `全景→近景`. `∿` is for what the list can't say — pick it and explain in the notes.

景别、角度、运镜都从固定的词里点，不用打字。镜头里变了（人走到跟前，全景成了近景；先不动，后来摇了）：点这一行末尾的 `→`，再点它变成了什么，存下来和导出都是 `全景→近景`。`∿` 是「说不清」：归不进这些词的时候选它，细节写进备注。

## Keys · 按键

| | |
|---|---|
| Space | play / pause · 播放 / 暂停 |
| C | cut · 落一刀 |
| hold C, ← → | choose `]` or `[` · 自己选朝向 |
| hold V | the frames around the playhead · 看前后帧 |
| ⌫ | remove the previous cut · 去掉前一刀 |
| ← → or swipe | step 1 frame · 走 1 帧（双指左右滑也一样） |
| ⌘ + ← → or swipe | step 1 second · 按住 ⌘ 走 1 秒 |
| ↑ ↓ | previous / next cut · 上一个 / 下一个切点 |
| - = | timeline: whole film / 3 min · 进度条：全片 / 3 分钟 |
| Q W E R | size / angle / movement / transition in · 景别 / 角度 / 运镜 / 进入方式 |
| ⌥Q ⌥W ⌥E | add a stage: it changes within the shot · 镜头里变了，往后接一段（加 ⇧ 退一段） |
| 1 2 3 | Split / Annotate / Scenes · 拆分 / 标记 / 分场 |
| ⌘E | export the shot list · 导出表格 |
| ? | all shortcuts · 全部快捷键 |

## Build · 自己编译

Only Apple's Command Line Tools are needed (`xcode-select --install`), not the full Xcode.

```
./build.sh
```

makes `../CutCut.app` (Apple silicon + Intel). The core has a self-test:

```
swift build --product selftest && .build/debug/selftest
```

Inside, the package is still called Lapian2 — the app's earlier name, 拉片2. The internal names were kept so that old projects and settings keep working.

程序内部的名字还叫 Lapian2（原名「拉片2」），没有改，这样旧的工程和设置都接得上。
