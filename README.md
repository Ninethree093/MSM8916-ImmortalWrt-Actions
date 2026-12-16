# ImmortalWrt-MSM8916-Actions

用 GitHub Actions 给 **高通 msm8916（OpenStick 系列 4G 棒子）** 编译 ImmortalWrt 固件的独立项目。

- 13 个机型，可单选一个或全编
- **只构建最新稳定版**：自动跟到 25.12 系列最新的 patch tag，内核锁定为该 tag 自带的内核
- 产物自动发布到 Releases，附完整包清单与校验和
- **刷机后可以单独编译 kmod 补装**，产物挂回同一个 Release（见「单独编译内核模块」）
- 25.12 / v25.12.x 已**实机验证可启动**；master 已编译通过（内核 6.18）

本仓库只保留 msm8916 相关的编译流程，其它机型（mt7620 / mt7621 / mt7628 / XG-040G / sy108 等）已移除。

## 关于本仓库

本仓库最初 fork 自 [`xuxin1955/Actions`](https://github.com/xuxin1955/Actions)（再往上是 [`P3TERX/Actions-OpenWrt`](https://github.com/P3TERX/Actions-OpenWrt)），现在已**脱离 fork 网络**，是独立仓库。

内容上只保留 msm8916：工作流全部重写，主分支为 `immortalwrt`，其它机型（mt7620 / mt7621 / mt7628 / XG-040G / sy108 等）已移除。

因为是独立仓库，这几点和以前不同：

- **没有 “Sync fork” 按钮**，不会被上游误覆盖。要跟随 immortalwrt 上游更新，改 `config/upstream.conf` 里的 `SERIES` 就行。
- **提 PR 直接指向本仓库**，不会再默认提交到上游。
- **许可证义务不因脱离 fork 而变**：自有文件沿用一路继承下来的 GPL-3.0（见文末「许可证」），上游署名保留在「致谢」一节。
## 工作流

| 工作流 | 作用 |
| --- | --- |
| `Build_imm_高通_8916.yml` | 编译 msm8916 固件的 13 个机型矩阵，自动发布 Release（标签 `MSM8916-<tag>-<日期>-V<构建号>`），手动 / `repository_dispatch` 触发 |
| `Build_kmods_msm8916.yml` | **单独编译 kmod / 额外软件包**，产物挂到指定的固件 Release 上（见后文） |
| `Build_bootloader_msm8916.yml` | 编译 lk2nd / lk1st 引导（`aboot.bin`、`lk2nd.img`），产物名 `msm8916-bootloader` |
| `Check_repo.yml` | **push / PR 自动跑**，几秒钟完成：机型表一致性、脚本语法、工作流 YAML、版本配置、kmods 默认值 |
| `Watch_upstream.yml` | 每周一探测上游：报告最新稳定版、这个 tag 构建过没有、内核和 target 兼不兼容；`AUTO_BUILD=1` 时可自动开编 |

前三个要手动触发；后两个是自动的，`Check_repo` 负责「别等到两小时后才炸」，`Watch_upstream` 负责「上游发了新版别漏编」。

固件构建分三段：

```
build  job × 1    编一次包（434 个 CONFIG_PACKAGE_*=y），额外产出一个 ImageBuilder tarball
       ↓  artifact: imagebuilder（tarball 514 MB + build.config + manifest.txt）
image  job × 13   解包 IB → make image PROFILE=DEVICE_<机型> PACKAGES=<清单> FILES=<覆盖层>
                  1~2 分钟一个，并行
       ↓
publish job       等全部机型结束，汇总所有产物 → 生成全量 sha256sums → 发一次 Release
```

**为什么是两段而不是 13 个 job 各编一遍**：以前 13 个 job 各编一遍，墙钟时间就等于单个 job 的
冷编时间（56 分钟），缓存也只能覆盖 dl / 工具链 / ccache，真正吃时间的 `build_dir/target-*`
既塞不进 10 GB 配额、也不能让 13 个 job 各下一遍。改用 OpenWrt 官方的
[ImageBuilder](https://openwrt.org/docs/guide-user/additional-software/imagebuilder) 之后，
「编译」这件事只做一次，产物（预编译包 + 预编译内核 + 打镜像用的 host 工具）整体缓存起来，
13 个机型各自解包 IB 装包拼镜像 —— 全程零编译。

**image 阶段的包清单从哪来**：从代表机型的固件 manifest 来，不是从 `.config` 来。
`make image` 的 `PACKAGES=` 不是可选项 —— IB 自己的默认清单只有 40 个包、还含 7 个项目
故意没编的（`wpad-basic-wolfssl`、`block-mount`、`nftables` 等），照它打出来的固件少 370 个包。
但 `.config` 里那 437 个 `CONFIG_PACKAGE_*=y` 也不能直接用：95 个不是包
（`dnsmasq_full_dhcp`、`ATH_DFS`、`TAR_ZSTD` 是 `Config.in` 的编译选项；
`libcurl`、`libgcc`、`libbz2` 在 apk 里叫 `libcurl4`、`libgcc1`、`libbz2-1.0`）。
manifest 是「这台机器实际装了哪些包」的权威答案（411 个真实包名），
换掉机型固件包、再剔掉没编的，就是每个机型该装的那 408 个。
细节见 `scripts/ib-packages.sh` 头部。

**为什么不是「1 个 job 串行出 13 套固件」**：13 个机型的 modem / wcnss 固件不同，各需独立 rootfs，
这要 `CONFIG_TARGET_PER_DEVICE_ROOTFS`，而它依赖 `CONFIG_TARGET_MULTI_PROFILE` —— 打开会改掉
`DEVICE_CHECK_PROFILE` 的 kconfig 符号名，13 个机型文件全要重写；而且单 job 串行打 13 个 rootfs
要 10~15 分钟，白扔并行。IB 把机型差异表达在 profile 的 `Target-Profile-Packages` 里，两件事都绕开了。

**为什么 publish 单独一段**：以前 13 个 job 各自调 release-action 往同一个 tag 里塞文件，能不能全传上去看运气；而 `config.buildinfo`、`sha256sums` 这类文件名不带机型，只能靠「非 jz02v10 机型直接删掉」来避开覆盖，代价是全机型发布时校验和只覆盖了 jz02v10。现在元数据统一加机型后缀保留，校验和由 publish 一次性算全量。

### 和 AutoBuildImmortalWrt 的关系

[`AutoBuildImmortalWrt`](https://github.com/Ninethree093/AutoBuildImmortalWrt) 走的是另一条路：
**不编译**，直接 `docker run immortalwrt/imagebuilder:<target>-openwrt-<版本>` 拉预编译的
ImageBuilder 镜像，`make image` 时从官方二进制源装包，一次 5~10 分钟，不需要任何缓存。

它的好处很明确，但**核心那一步搬不过来**：官方 ImageBuilder 里没有 `msm89xx` target
（immortalwrt 源码 `target/linux/` 下没有这个目录，`releases/*/targets/msm89xx/` 也是 404）。
把本项目的 411 个固件包和上游 `aarch64_generic` 五个源逐个比对：**225 个上游有**，但其中
76 个版本已经漂移（feeds 跟分支 HEAD，上游二进制是发布快照），另有 186 个上游根本没有
（143 个 kmod + 43 个其它：源码树核心包 / libc / 工具链库 / 本项目自定义包）。所以冷编这一步只能自己来。

能搬的三件事已经落地：

| 参考项目的做法 | 本项目对应实现 |
| --- | --- |
| IB 是现成产物，按 tag 从镜像库取 | 自建 IB 按 key 备份到 `ib-cache` 预发布标签；Actions 缓存未命中时先从这里取，不再怕 7 天过期 / 10 GB 配额淘汰 |
| 触发时拼 `PACKAGES` 字符串，按需加/减包 | 触发参数 `drop_packages`：只改 image 阶段的清单（追加 `-<包名>`），瘦身固件不用重编 IB |
| `custom_router_ip` / PPPoE 做成触发输入，`99-custom.sh` 首启落地 | 触发参数 `lan_ip`：首启 `99-custom-lan-ip` 写入管理地址，同样不用重编 IB |

没搬的：Docker 镜像环境（我们直接解包自建 IB 更快，省一层容器）；官方二进制源装包（版本/ABI
漂移，要钉死 feeds 到发布快照才可能，收益不确定，暂不做）。

实测（2026-12-16，`#16` / `#17`）：默认参数、IB 缓存命中，全 13 机型 **4 分 34 秒**（build 24 s /
image ×13 2 分 00 秒 / publish 1 分 51 秒，105 个资产）；单机型带 `drop_packages` 剔 docker 组 10 个包
+ `lan_ip=192.168.80.1` 为 2 分 49 秒，固件 manifest 从 411 包降到 401 包、docker 组一个不剩。


## 源码版本：只跟最新稳定版

版本策略只有一个开关 —— `config/upstream.conf`：

```ini
SERIES=25.12      # 只构建这个稳定版系列
AUTO_BUILD=0      # 0=只报告，1=上游发新版时自动开编
```

`setup` job 用 `git ls-remote` 取该系列下最大的 patch tag（`v25.12.0/1/2` → `v25.12.2`），
全流程钉在这一个**不可变 tag** 上，build / image 所有 job 共用同一个版本。

| 场景 | 要做什么 |
| --- | --- |
| 上游发 `v25.12.3` | 什么都不用做，`auto` 自动跟到 25.12.3 |
| 上游发新系列 `v26.03.0` | 改 `SERIES=26.03`，并先确认 target 已适配新内核 |
| 临时想编某个特定版本 | 触发时把 `source` 填成 `v25.12.1` 这样的具体 tag |

`source` 输入默认是 `auto`（**字符串，不再是下拉**）。填了具体值就用那个值，仍会校验上游确实有这个 ref。

> **为什么把下拉去掉了**：分支会漂移 —— `openwrt-25.12` 上游一有提交，缓存 key 就变，每次都是冷启动。
> tag 不可变，同一个 tag 反复跑缓存必命中。这是「稳定高效」的前提，不是为了少点两下。

- **触发方式**：手动（Actions → Run workflow）、`repository_dispatch`、以及 `Watch_upstream` 在 `AUTO_BUILD=1` 时的自动触发
- **机型**：下拉 `device`，`all` = 全部 13 个，否则只编选中的那个
- **构建机**：`runner` 下拉，`arm`（默认，`ubuntu-24.04-arm` 原生 arm64）/ `x86`（`ubuntu-24.04` 兜底）
- **按需剔除包**：`drop_packages`，空格或逗号分隔的包名（如 `docker dockerd containerd runc`），只走 image 阶段，不改 `.config`、不重编 IB；只能剔固件里本来就有的包，写错会提前报错
- **管理地址**：`lan_ip` 默认 `192.168.10.1`；填别的值时由首启脚本 `99-custom-lan-ip` 生效，同样不用重编 IB

> **换 arm64 runner 不会更快**，这点和 Debian/Ubuntu 那套镜像不一样：那边 `mmdebstrap` 在 x86 上要 QEMU 模拟 arm64，换原生 arm64 是数量级差别；而 OpenWrt 是交叉编译，x86 runner 上跑的就是 x86_64 的交叉编译器，**没有模拟开销**。所以 arm 只是省掉跨架构那点损耗，实测差异在个位数百分比内。
>
> 两种架构的缓存 key 里都带了 `runner.arch`，各存一份。x86 编出的 `staging_dir/toolchain-*` 是 x86_64 宿主机二进制，restore 到 arm64 上会让工具链变成「能跑但架构不对」，报错五花八门（`Exec format error`、找不到 `crt1.o`）。

**只有稳定版 tag 才会显示正式版号**（`25.12.2`）；手动填分支编出来是 `25.12-SNAPSHOT`。

### 时间都花在哪

实测（4 核 ARM runner，全部 13 机型）。五次构建，对应五种缓存状态：

| 阶段 | `#4` 旧方案<br>全冷 | `#9` 两段式<br>全冷 | `#8` 工具链<br>命中 | `#10` IB 命中<br>优化前 | `#11` IB 命中<br>优化后 |
| --- | --- | --- | --- | --- | --- |
| 准备（checkout → feeds → defconfig） | 3 min | 2.7 min | 3.5 min | — | — |
| `make download` | 7.8 min | 6.3 min | 0.5 min | — | — |
| `make -j$(nproc)`（编包 + 产 IB tarball） | 68 min | **47 min** | **34 min** | — | — |
| build job 小计 | 82 min | **58.6 min** | **40.5 min** | 2.3 min | **0.4 min** |
| image job ×13（并行） | — | **2.5 min** | **2 min** | 2.5 min | 2.3 min |
| publish | 0.5 min | 3.8 min | 4.5 min | 4.2 min | **1.3 min** |
| **合计墙钟** | **85 min** | **65 min** | **47.5 min** | **9 min 07 s** | **4 min 15 s** |

`make image` 单个只要 **46~49 秒**（13 个并行，墙钟 2 分半），全程零编译 ——
这就是两段式要买的东西：把「编译」从 13 次降到 1 次。

冷启动那 47 分钟没有捷径 —— 434 个包在 4 核上就是这么久（工具链 2.2 GB 要重编）。
真正决定「日常用起来快不快」的是 IB 命中：源码 tag 没变、配置没改，整条链
**4 分 15 秒**出全 13 个机型（`#11` 实测：build **23 秒**、33 个步骤全 skipped，
publish **40 秒**传完 3.23 GB）。

从 `#10` 到 `#11` 省下的 4 分 52 秒来自两处，都不是算法改进，只是「别做无用功」：

- **build 23 秒**（原 2 分 16 秒）：把 IB 缓存 restore 提到 Checkout 之后，
  拿到 `cache-hit` 就把「释放磁盘 48 s / 装 apt 依赖 56 s / 编 mkbootimg / 装 python 工具」
  全部 `if` 掉 —— 这些只有编译才需要。
- **publish 40 秒**（原 4 分 10 秒）：`ncipollo/release-action` 逐个串行上传，
  改成 `gh release create` 建空壳 + `xargs -P 6` 并发 `gh release upload`，
  3.23 GB 从 13 MB/s 提到 80 MB/s。

**冷启动只付一次，而且只付在一个分支上**。`actions/cache` 的缓存绑定分支，
非默认分支建的缓存默认分支看不见 —— 所以重构验证期的所有缓存（`owtoolchain` 2.2 GB、
`dl` 1.7 GB、`ib` 0.54 GB）在合回 `immortalwrt` 后全部作废，`#9` 就是这么来的 65 分钟。
合回后必须主动跑一次把缓存建在默认分支上，之后所有分支才共享。

> 顺带一个把「全量构建缓存」这条路彻底否掉的实测数据（`#4` 的构建体积统计）：
> `build_dir` **20 GB**、`staging_dir` 2.7 GB。仓库缓存配额只有 10 GB，
> 想缓存整个构建树根本没门 —— 这正是改用 ImageBuilder（tarball 只有几百 MB）的直接原因。

> **等价性怎么验证的**：`#8` / `#9` 用 IB 打出的 jz02v10 固件，包清单与 `#4` 用 buildroot 打出的
> **完全一致**（411 个包 / 12035 字节）。`#8` 那次 `cmp` 逐字节无差异；`#9` 只有 1 个包版本号
> 不同（`luci-i18n-cpu-perf-zh-cn`，luci feeds 版本滚动导致），包名集合完全相同。
> 也就是说「换成 IB」没有偷偷换掉固件内容。这是每轮重构都必须做的一次对照 ——
> 只比「能出镜像」不够，要比「出的东西一样」。

> 参考项目 `MSM8916-Linux-Actions` 的 179 秒也是同一个道理：它的 kernel 阶段整段命中缓存被跳过，
> image 阶段恒定 123~134 秒、里面零编译。它走的是「debootstrap 装上游预编译 deb」，
> 本项目没有上游二进制源可装（msm89xx 上游 `releases/*/targets/msm89xx/msm8916/packages` 是 404），
> 所以走 ImageBuilder 这条等价路径。

### 什么时候还会冷启动

缓存不是万能的。下面这张表是「改什么会让哪几份缓存失效」，按代价从高到低：

| 触发条件 | 失效的缓存 | 代价 |
| --- | --- | --- |
| **上游发新版**（`v25.12.2` → `v25.12.3`） | 全部（key 里带 `source`） | **65 min，无法避免** |
| 改 `config/base.config` 或 `config/devices/*.config` | IB + 工具链 + dl 三份 | 65 min |
| 改 `scripts/files-8916/**`（固件覆盖层） | 只有 IB | 47 min（工具链/dl 还命中） |
| 改 `scripts/msm89xx/**`（驱动、补丁、镜像规则） | 只有 IB | 47 min |
| 改 `scripts/build-config.sh` / `prepare-files.sh` / `diy-part*.sh` | 只有 IB | 47 min |
| 换 runner 架构（arm ↔ x86） | 全部（key 里带 `runner.arch`） | 65 min |
| 7 天没构建 | 全部被 GitHub 删掉 | 65 min，**已由 `keepalive` 兜住** |
| 缓存超 10 GB 被 LRU 淘汰 | 随机某一份 | 看淘汰的是哪份 |
| Actions 缓存没了，但 `ib-cache` 备份还在 | 无（自动回退取备份） | 0（多花约 20 秒下载） |
| 在 PR / 功能分支上跑 | 无 | **0** —— 默认分支的缓存全仓库可见 |
| 改 README / docs | 无（不在 `hashFiles` 里） | 0 |
| 重跑同一次构建 | 无 | 0 |

三条值得记住的：

**一、唯一不可避免的是上游发新版。** 新版本的包和内核都要重编，`source` 变了
key 就全变。按 immortalwrt 的稳定版节奏，这是几周一次，一次 65 分钟。

**二、改配置最贵。** `config/base.config` 同时是 IB、工具链、dl 三份缓存的
key 依据 —— 加一个包、删一个包，三份全废，直接回到 65 分钟。所以调整包清单
要攒着一起改，别一次改一个包试一次。

**三、分支完全不影响。** key 里的 `branch` 是 `openwrt-25.12`（tag 映射的
源码分支），不是 git 分支；而 `actions/cache` 的可见性规则是「默认分支的缓存
对所有分支可见」。所以在 PR 上跑、在功能分支上跑，只要配置没动，一样是
9 分钟量级 —— 不需要每次改代码都重付冷编。

> 第七条那个「7 天过期」是真实存在的坑：`actions/cache` 会删掉 **7 天内
> 未被访问**的条目，而这个工作流只在发新版时触发。没有 `keepalive` 的话，
> 两个版本之间隔超过 7 天，缓存就没了 —— 而且症状是 `cache miss`，
> 日志里和第一次跑长得一模一样，根本看不出是「缓存过期」还是「缓存没命中」。
> `keepalive` job 每 3 天 restore 一次刷新访问时间，不编译、不发布 ——
> 实测 1 分 51 秒（五份缓存共 4.6 GB 全部命中），一个月约 20 分钟 runner 时间。

### 四份缓存

| 缓存 | key 依据 | 省掉什么 | 保留份数 |
| --- | --- | --- | --- |
| `ib-msm8916-*` | 分支 + 架构 + tag + 配置指纹 | **整个编译**（82 → 2 min） | 1 |
| `dl-msm8916-*` | 分支 + tag + 配置指纹 | 下载源码包（7.8 → 1.5 min） | 1 |
| `owtoolchain-*` | 分支 + tag + 配置指纹 | 主机工具 + 交叉工具链整套构建（~12 min） | 1 |
| `ccache-msm8916-*` | 分支 + tag + run_id | C 编译 | 1 |

key 里必须带**源码 tag + 配置指纹**：源码一更新或配置一改就得换 key，否则旧 stamp 会让 `make`
跳过编译，产出和源码对不上的固件 —— 这种错要到设备上才暴露，很难查。

`ib` 的 `restore-keys` **故意留空**（其它三个都回到同 tag 为止）：IB 里装着某个 tag 编出来的内核和包，
跨 tag 复用等于拿旧内核打新版本号。上游发新 patch 版时冷编一次，比产出错固件划算。

仓库缓存配额只有 10 GB，四份加起来约 7 GB（ib 0.4 + dl 2.7 + 工具链 2.5 + ccache 1.5），
`cleanup` job 每次跑完按上表的份数裁剪。`ccache -M 3G` 也是这个原因 —— IB 命中时它根本用不上，
只在「换 tag 冷编」时救一次急，不能让它把 IB / dl / 工具链挤掉。

Actions 缓存之外，`ib` 还有一份**不占配额、不过期**的备份：编好的 IB 按 key 上传到
`ib-cache` 预发布标签（只保留最新 2 个 key，约 1 GB）。Actions 缓存未命中时 build job
会先 `gh release download` 取备份，取到就跳过 47 分钟冷编并顺手回填 Actions 缓存。
`ib-cache` 是自动维护的缓存，不是固件发布，别手动删。

### 缓存为什么用 restore + save，而不是 actions/cache

`actions/cache` 的自动保存在 post 步骤，条件是 `success()`。实测踩过：编译**成功了**，却死在后面的
统计步骤上，于是 40 分钟编出来的工具链一份都没存下来，下一轮只能从零再编。

现在拆成显式两步：

- `actions/cache/restore@v5` —— 需要时恢复
- `actions/cache/save@v5` —— 挂 `always()`（失败也存）、`continue-on-error: true`（存缓存失败绝不能
  带走编译成果）

IB 命中（Actions 缓存或 `ib-cache` 备份）时这几步全部跳过（`if: steps.gate.outputs.need == 'true'`），因为那时连源码都不 clone。

### 内核：锁定源码自带，没有第二种结果

不做任何独立的内核选择。克隆之后、打入 msm89xx target 之前，读源码自带的
`target/linux/generic/kernel-*`：

1. 源码自带 ∩ 覆盖层已适配（有 `config-<ver>`）里，正好等于 target 声明的版本 → 用它
2. 否则取交集里最新的
3. 交集为空 → **直接失败**，并打印「源码自带 / 覆盖层已适配 / target 要求」三份清单

第 3 条是这次重构改的：以前是「一个都没有就回落 target 的版本，下一步再报错」，中间还可能悄悄
换成别的内核。现在**要么用稳定版自带的内核，要么失败** —— 要换内核就换源码 tag，这是唯一保证。

| 源码 | 自动选的内核 |
| --- | --- |
| `v25.12.x` | 6.12 |
| `master` | 6.18（随上游变化） |

选定值写进 `KERNEL_PATCHVER`，由 `diy-part1.sh` 覆盖 target 里写死的 `KERNEL_PATCHVER:=7.3`。

### 各源码的验证情况

| 源码 | 内核 | 状态 |
| --- | --- | --- |
| `v25.12.x` | 6.12 | ✅ 已编译并**实机启动成功**（jz02v10） |
| `master` | 6.18 | ✅ 已编译通过（2026-11-07），未实机验证 |
| ~~`v24.10.x`~~ | 6.6 | ❌ 已移除：defconfig 会把 msm89xx target 裁掉 |

内核版本对上只是必要条件，能不能编通还取决于 `scripts/msm89xx/target/linux/msm89xx/patches-<内核版本>/` 的补丁是否够用。25.12 这条路已经跑通并实机验证过。

## 软件源（固件里的 apk / opkg 源）

固件里的软件源在构建时**按源码版本生成**，不再是写死的快照地址：

| 源码 | 软件源根 |
| --- | --- |
| `v25.12.2` | `https://downloads.immortalwrt.org/releases/25.12.2` |
| `openwrt-25.12` | `https://downloads.immortalwrt.org/releases/25.12-SNAPSHOT` |
| `master` | `https://downloads.immortalwrt.org/snapshots` |

只写 `aarch64_generic` 的 5 个通用源：`base` / `luci` / `packages` / `routing` / `telephony`。

- **不写 target 源**：本 target（`msm89xx/msm8916`）上游没有发布，`releases/*/targets/msm89xx/msm8916/packages` 是 404
- **也不写 `targets/armsr/armv8`**：那是 armsr 设备的 target 源，里面的 kmod 装到 msm8916 上会直接把系统搞坏

25.12 / master 都用 apk，生成 `files/etc/apk/repositories.d/distfeeds.list`；同时也会写一份 `files/etc/opkg/distfeeds.conf`（留给将来可能用 opkg 的分支，当前分支用不到）。要加自己的源，写 `/etc/apk/repositories.d/customfeeds.list`。

## 产物与发布

每次构建成功都会自动发一个 Release：

```
MSM8916-<源码>-<日期>-V<构建号>
例：MSM8916-v25.12.2-2026.11.06-V21
```

Release 正文包含编译时间、机型、版本类型（稳定版 / 快照版）、源码、内核、管理地址，以及本次实际带上的 `luci-app-*` 清单。

**每个机型**附 9 个文件（全机型发布时这些文件平铺在同一个 Release 里，靠文件名里的机型区分）：

| 文件 | 用途 |
| --- | --- |
| `*-squashfs-sysupgrade.bin` | **日常升级用这个**（系统内 / Web 在线升级） |
| `*-squashfs-system.img` | 首次刷机的 rootfs，改名为 `rootfs.img` |
| `*-squashfs-boot.img` | 首次刷机的内核，改名为 `boot.img` |
| `*.manifest` | 本次固件的完整包清单 |
| `config.buildinfo.<机型>` / `feeds.buildinfo.<机型>` / `version.buildinfo.<机型>` | 构建输入快照，便于复现 |
| `profiles.json.<机型>` | 该机型在源码里的 profile 定义 |
| `config.<机型>.config` | **构建时实际使用的完整 .config**，单独编译 kmod 时作基线 |
| `meta.<机型>.txt` | 机型 / 源码 / 内核 / 提交号等一行一个字段，便于脚本解析 |

校验和有两级：

- `sha256sums` —— 整个 Release 的全部文件
- `sha256sums.<机型>` —— 只覆盖该机型自己的文件（一次编 13 个机型时文件有一百多个，只看自己那份就够）

```sh
sha256sum -c sha256sums              # 全量
sha256sum -c sha256sums.jz02v10      # 只验自己机型
```

一次构建（包括 `device=all`）只发**一个** Release，13 个机型的文件平铺在同一页，靠文件名里的机型区分（排序后同机型的会挨在一起）。Release 正文用折叠块给每个机型单独列出「你要下哪几个文件」。

### 什么时候才发 Release

**只有全部机型都编译成功才发。** 任一机型失败，本次运行一个 Release 都不产生。

发布前还有一道产物完整性校验，逐个机型检查：

- `*-squashfs-sysupgrade.bin`、`*-squashfs-system.img`、`*-squashfs-boot.img`、`*.manifest` 必须存在且非空
- `sysupgrade.bin` 体积必须大于 20 MB（msm8916 的固件在 100 MB 量级，低于这个数一定不是完整固件）

任何一项不满足就中止发布并 `::error::` 指出缺哪个机型的哪个文件。

> 之所以加这道校验：早期 `Organize files` 的条件只有 `!cancelled()`，而「未取消」包含「前面步骤失败」，于是 `make` 失败后这一步照样把 `bin/targets` 下的空目录标成成功传上去，最终发出一个只有 4 个元数据文件、**0 个固件**的 Release（2026-12-01 的 V33 就是这样）。现在上传和发布都挂在编译成功上，并且不信任 artifact 是否存在，只认真实文件与体积。

构建过程中还会额外上传 `build-config-<机型>` artifact（含最终的 `.config` 和 `feeds.conf.default`），排查问题时用得上。

## 单独编译内核模块（刷机后补装 kmod）

> **为什么需要这个**：`msm89xx` 是本项目自带的 target，上游不发布它的软件源，固件只能挂 `aarch64_generic` 的通用包源，`kmod-*` 一律装不上。想在刷机后补一个 exfat、USB 网卡、WireGuard 之类需要内核模块的东西，**只能重新编译**。

工作流 `Build_kmods_msm8916.yml` 做的事就是「用同一份源码 + 同一份 .config，只编包不产固件」：

| 输入 | 说明 |
| --- | --- |
| `release_tag` | 要挂到哪个固件 Release，如 `MSM8916-v25.12.2-2026.11.06-V21` |
| `source` | `auto`（默认，从 Release 说明里读）或手动指定分支/tag |
| `device` | 取哪个机型的 `config.<机型>.config` 作基线，默认 `jz02v10` |
| `packages` | 空格或逗号分隔的包名，**默认 `kmod-fs-exfat`**；一次可以填多个，如 `kmod-fs-exfat,kmod-usb-net-rtl8152` |
| `upload` | 是否把产物挂回该 Release |

> **不支持「全量编译」**：早期提供过 `all-kmods`（开 `CONFIG_ALL_KMODS` 把上千个 kmod
> 一起打开），已经移除，原因有两条：
>
> 1. **太慢且几乎全白编**：一次两小时起步，而产物最后要用固件 manifest 过滤掉固件里
>    已有的包，实测上千个只剩几个。
> 2. **非上游 target 上会撞上游自己的坑**：`msm89xx` 的 `config-6.12` 只覆盖固件实际用到
>    的那批 kmod，全量打开会引入大量目标配置里没有的内核符号；更直接的是有些包的依赖
>    声明本身就不全——例如 `kmod-usb-gadget-fs` 的 `g_ffs.ko` 引用了
>    `kmod-usb-gadget-eth` 的 `u_ether.ko`，却没在 `DEPENDS` 里声明，只有两个包同时被
>    打开时才会暴露成 `missing dependencies ... u_ether.ko`。
>
> 所以现在**只接受明确的包名**，填 `all-kmods` 会被直接拦下并报错。要长期带着某个模块，
> 更好的做法是把它写进 `config/base.config` 重编固件（见「已知限制」）。


流程：

1. 从目标 Release 里下载 `config.<机型>.config` —— 它是固件构建时 `defconfig` 之后的完整配置，能精确复现内核配置
2. 用同一个分支/tag 克隆源码，跑同一套 target 覆盖、feeds 钉版
3. 先 `make tools/install toolchain/install target/compile`，再 `make package/<目录>/compile`，不产固件

   > 三步准备不能省。`package/<目录>/compile` 只负责包本身，主机工具和内核的依赖只挂在 `make world` 的链上；直接调它会在 `staging_dir/host/bin/openssl` 报 127。而且 kmod 编译要用内核的 `Module.symvers` 算符号校验，内核必须真编，只 `prepare` 不够。
4. 打包成 `kmods-<源码>-<机型>-<内核>-<时间>.tar.zst`，里面含 `packages/`、`COMPAT.txt`、`install.sh`

   同目录还会给一份 `<同名>.sha256`。固件那次算的 `sha256sums` 不覆盖 kmod —— 它是事后追加到同一个 Release 的，所以单独出一份 tarball 校验和：

   ```sh
   sha256sum -c kmods-*.tar.zst.sha256
   ```

打包时会用固件自带的 `<机型>.manifest` **剔除固件里已经有的包**，只留真正需要补装的。

> 这一步不能省。`.config` 里 143 个 kmod 全是 `=y`（固件本来就带），不过滤的话补装包会变成 144 个 / 2.9 MB，中间还夹着 `kernel`、`libc`、`libgcc` 这类系统包，而 `install.sh` 是 `apk add` 全部包——在运行中的设备上重装 kernel 有风险。过滤后实测只剩 3 个（两个 kmod + 一个依赖的 firmware）。
>
> 如果请求的包在固件里本来就有，日志会显示「已在固件中，无需补装」，不会当成失败。

在设备上装：

```sh
tar --zstd -xf kmods-*.tar.zst
cd kmods
sh install.sh        # 自动判断 apk / opkg
```

**兼容性前提**：kmod 的 vermagic 与内核版本、内核配置绑定。产物只对**同一个 Release 编出来的固件**有效，跨 Release 混装会被内核拒绝加载（报 `version magic ... should be ...`）。`COMPAT.txt` 里记了源码分支、内核 PATCHVER、配置 SHA256，对不上就别装。

> `device` 只影响取哪份 `.config` 作基线。同一 Release 内各机型的差异只有 modem/wcnss 固件包，与 kmod 无关，所以**任选一个机型编出来的 kmod，对同一 Release 的所有机型通用**。


## 支持机型

13 个机型只对应 **8 份 DTS**：UFI001C 系列 5 个型号共用 `msm8916-thwc-ufi001c`，SP970 的 V10 / V11 共用 `msm8916-gexing-sp970`，其余各自独立。

下表由 `scripts/device-table.sh` 从 `scripts/msm89xx/target/linux/msm89xx/image/msm8916.mk` 生成，**不要手改**——手改会和设备定义对不上，`Check_repo` 会直接报错。加机型时先改 `msm8916.mk`，再跑 `scripts/device-table.sh --write-readme` 同步这张表。

<!-- device-table:begin -->
| 机型 | 厂商 | 型号 | 设备树 | 说明 |
| --- | --- | --- | --- | --- |
| `ufi001c` | Zhihe | OpenStick UFI001C | `msm8916-thwc-ufi001c` | 与 `ufi103s`、`qrzl903`、`w001`、`ufi003` 共用同一份 dts |
| `ufi001b` | Zhihe | OpenStick UFI001B | `msm8916-thwc-ufi001b` | 独立设备树 |
| `ufi103s` | Zhihe | OpenStick UFI103S | `msm8916-thwc-ufi001c` | 复用 `openstick-ufi001c` 的设备树 |
| `qrzl903` | Zhihe | OpenStick QRZL903 | `msm8916-thwc-ufi001c` | 复用 `openstick-ufi001c` 的设备树 |
| `w001` | Zhihe | OpenStick W001 | `msm8916-thwc-ufi001c` | 复用 `openstick-ufi001c` 的设备树 |
| `ufi003` | Zhihe | OpenStick UFI003 | `msm8916-thwc-ufi001c` | 复用 `openstick-ufi001c` 的设备树 |
| `uz801` | YiMing | OpenStick UZ801 | `msm8916-yiming-uz801v3` | 独立设备树 |
| `mf32` | XinXun | OpenStick MF32 | `msm8916-ufi-mf32` | 独立设备树 |
| `mf601` | BenTeng | OpenStick MF601 | `msm8916-ufi-mf601` | 独立设备树 |
| `wf2` | XinXun | OpenStick WF2 | `msm8916-xinxun-wf2` | 独立设备树 |
| `jz02v10` | Zhihe | OpenStick JZ02V10 | `msm8916-thwc-jz02v10` | 独立设备树 |
| `sp970v11` | GeXing | OpenStick SP970V11 | `msm8916-gexing-sp970` | 与 `sp970v10` 共用同一份 dts |
| `sp970v10` | GeXing | OpenStick SP970V10 | `msm8916-gexing-sp970` | 与 `sp970v11` 共用同一份 dts |
<!-- device-table:end -->

## 配置文件结构

13 个机型的 `.config` 有 **99% 是相同的**，只有 8 个符号跟着机型变（设备选择、profile、modem / wcnss / nv 三个固件包）。所以拆成两半：

```
config/
  base.config          13 个机型共用（约 345 KB）
  devices/<机型>.config 每个机型 8 行增量
  upstream.conf        跟踪哪个稳定版系列 + 是否自动开编
```

构建时用 `scripts/build-config.sh <机型> openwrt/.config` 把两份拼起来。拼接顺序不能反——kconfig 后出现的赋值覆盖先出现的，所以必须 base 在前、机型 delta 在后。

这样做的收益：

- 仓库少存 4.3 MB
- 改一个全局选项（换主题、加插件）只改 `base.config` **一处**，不用在 13 个文件里重复改（以前很容易漏改）
- 加机型只写 8 行 delta

> 拆分时做过符号级等价校验：13 个机型逐符号比对，与原 `config/<机型>.config` 完全一致。

## 选择机型

只有一个 `device` 下拉框：

- `all`（默认）= 全部 13 个机型，13 个 job 并行
- 具体某一个机型 = 只跑 1 个 job

工作流先跑一个 `setup` 任务解析名单，再把结果通过 `fromJSON` 喂给 `build` 的矩阵。机型清单直接从 `config/devices/*.config` 派生，不再是工作流里维护一份 `ALL_DEVICES` 列表——以前那份列表和实际文件很容易不同步。

**增删机型**（两处）：

1. 加 `config/devices/<机型>.config`（照抄一个现有的，把机型名换掉）
2. `inputs.device.options` 里加一行

`strategy.matrix` 和 `setup` 的机型清单都是动态的，不用动。

## 默认插件

`config/base.config` 里已经调好，13 个机型一致：

- **不含** `luci-app-simadmin`（`CONFIG_PACKAGE_luci-app-simadmin is not set`）
- **包含** `luci-app-openclash`（`CONFIG_PACKAGE_luci-app-openclash=y`，来自 `small` feed）

需要改的话直接改 `config/base.config` 里对应那行，13 个机型一起生效。只想改某个机型，就写进 `config/devices/<机型>.config`（后拼接，会覆盖 base）。

- 管理地址：`192.168.10.1`（可用触发参数 `lan_ip` 在首启时改掉，不用重编 IB）
- 默认用户：`root`，默认密码：空

## 触发参数：只走 image 阶段的定制

两个参数都只影响 image job 的输入（PACKAGES 清单 / 覆盖层），**不改 `.config`、不重编 IB**，
热缓存下 4 分多钟出全机型：

| 参数 | 默认 | 作用 | 例子 |
| --- | --- | --- | --- |
| `drop_packages` | 空 | 从固件里剔除包（空格或逗号分隔），实现是往 `PACKAGES` 追加 `-<包名>` | `docker dockerd containerd runc tini luci-app-docker luci-app-dockerman luci-i18n-docker-zh-cn luci-i18n-dockerman-zh-cn` |
| `lan_ip` | `192.168.10.1` | 首启脚本 `99-custom-lan-ip` 写入的 LAN 地址 | `192.168.80.1` |

```text
drop_packages = docker,dockerd,containerd,runc,docker-compose,tini,luci-app-docker,luci-app-dockerman,luci-i18n-docker-zh-cn,luci-i18n-dockerman-zh-cn
lan_ip        = 192.168.80.1
```

几点说明：

- `drop_packages` 只能剔**固件里本来就有的包**（清单来自 411 个包的 manifest），写错名字会直接报错，不会静默忽略
- `-<包名>` 只去掉显式安装；别的包硬依赖它时 apk 仍会作为依赖装回来，最终以固件 `*.manifest` 为准（比如只剔 `docker` 不剔 `luci-app-dockerman`，docker 会被它依赖装回来；整组剔除才是真瘦身）
- `kernel` / `base-files` / `libc` 等底层包由 IB 按版本自己补，不允许剔
- 真正想把某个包**从源头去掉**（省冷编时间）要改 `config/base.config`，那会触发 IB 重编；只是不想要它进固件，用 `drop_packages` 就够了
- 剔除记录会写进 `meta.<机型>.txt` 和 Release 说明

## 目录说明

```
.github/workflows/               全部工作流（固件 / kmod / bootloader / 自检 / 上游监视）
config/base.config               13 个机型共用的 .config
config/devices/<机型>.config      每个机型 8 行增量
config/upstream.conf             跟踪的稳定版系列（SERIES）+ 是否自动开编（AUTO_BUILD）
diy-part1.sh                     打入 msm89xx target / package / toolchain，追加 feeds
diy-part2.sh                     改默认 IP、主题、files-8916 覆盖、校验 fullcone 补丁
check-patches.sh                 编译前 backports 补丁预检
scripts/build-config.sh          base.config + 机型 delta → .config
scripts/ib-packages.sh           manifest → IB 的 PACKAGES 清单（image job 用）
scripts/ib-drop-packages.sh      按 drop_packages 追加 -<包名>（image job 用）
scripts/check-files-overlay.sh   校验 files-8916：每个 init.d 脚本都有人 enable、引用名对得上
scripts/find-package.sh          包名 → make 目标目录（kmod 编译用）
scripts/deps-ubuntu.txt          编译依赖清单（不用再 curl 远程文件当包名执行）
scripts/msm89xx/                 msm8916 的 target / package / toolchain 源码
scripts/files-8916/              固件里的 /etc 覆盖文件（网络、apk/opkg 源、modem 初始化等）
scripts/diy-part.sh              修 onionshare-cli 依赖警告
scripts/show_hardware_info.sh    打印 runner 硬件信息
docs/适配实录.md                  改造过程、问题档案与可复用方法
flash.zip                        首次刷机用的线刷包
```

## 已知限制

**固件只能挂 `aarch64_generic` 的通用包源，`kmod-*` 一律装不上。**

这不是配置问题，是架构限制：`msm89xx` 是本项目自带的 target，上游不发布它的 target 源（`releases/*/targets/msm89xx/msm8916/packages` 是 404）。而 `targets/armsr/armv8` 虽然能 200，但那是 armsr 设备的 target 源，它的 kmod 装到 msm8916 上会把系统搞坏，所以特意不写进软件源。

影响：想加任何需要内核模块的功能——exfat / ntfs 文件系统、USB 网卡声卡驱动、各类 VPN 的内核部分、额外 QoS 模块——**都必须重新编译固件**，没有在线安装这条路。

可行的替代路径：

| 做法 | 适用 |
| --- | --- |
| 把 `CONFIG_PACKAGE_kmod-xxx=y` 写进 `config/base.config`，重编固件 | 长期需要 |
| 用 `Build_kmods_msm8916.yml` 单独编 kmod，传到设备装 | 已刷机、只补一两个模块 |

纯用户态的包（`luci-app-*`、`curl`、`python3` 之类）不受影响，正常 `apk add` 就能装。

### 上游 rust 包的坑（已规避）

`feeds/packages/lang/rust/Makefile` 里写死了 `--set=llvm.download-ci-llvm=true`，rustc 的 bootstrap 会按版本对应的 commit 去 `ci-artifacts.rust-lang.org` 下载**预编译 LLVM**。稳定版的 commit 常常没有这份产物，于是：

```
downloading https://ci-artifacts.rust-lang.org/rustc-builds/<commit>/rust-dev-<ver>-x86_64-unknown-linux-gnu.tar.xz
curl: (22) The requested URL returned error: 404
ERROR: failed to download llvm from ci
ERROR: package/feeds/packages/rust [host] failed to build.
```

2026-12-01 的构建就死在这里。关掉 `download-ci-llvm` 并不划算——那会改用源码编译 LLVM，单这一步就要 1~3 小时。

本仓库的配置里所有 rust 相关包都是关闭的，这个 host 包用不上，所以构建时会由 `scripts/fix-rust-host.sh` 把它的 Makefile 换成占位文件，让这个目录下无事可做。

- 脚本会先检查 `.config`：只要发现有 rust 相关包被启用（`shadowsocks-rust-*`、`rustdesk-*`、`python3-cryptography` 等），就**不替换**，只打告警，保持上游行为
- 判断只看「实际选中的包」，会跳过 `*_INCLUDE_*` 这类 app 内部子开关。例如 passwall 本体关闭时，`CONFIG_PACKAGE_luci-app-passwall_INCLUDE_Shadowsocks_Rust_Client=y` 只是一行残留，并不会选中任何 rust 包
- 想恢复上游原始 Makefile：`git -C openwrt/feeds/packages checkout -- lang/rust/Makefile`，或重新 `./scripts/feeds update -a`

如果你确实需要某个 rust 包，把 rust 的 `PKG_VERSION` 换成一个 `ci-artifacts` 里仍有产物的版本，或者接受源码编译 LLVM 的耗时。

### fullcone NAT 由上游提供

固件里的 fullcone NAT 支持来自 immortalwrt 自带的 `firewall4` 补丁，两条分支都有：

```
package/network/config/firewall4/patches/001-firewall4-add-support-for-fullcone-nat.patch
```

本仓库**不再提供自己的副本**。以前 `scripts/msm89xx/` 里存了一份旧版（关键行是 `zone.dflags.helper = false`，上游新版是 `true`），`diy-part1.sh` 会把它覆盖到源码树上，反而把上游较新的实现改回旧内容，之后还得 `git checkout` 还原。那份副本已删除，`diy-part2.sh` 只负责确认树里确实有 fullcone 补丁。

> 顺带修掉一条假告警：原先的校验拿旧版的字符串 `zone.dflags.helper = false;` 去匹配上游新版补丁，必然不匹配，于是每次构建都打一条 `firewall4 patch verify: failed`，看起来像 fullcone 丢了。实际一直是好的。

## 刷机

- 首次刷机：下载仓库里的 `flash.zip` 并解压 —— **不执行这一步无法开机**
  - 把 `immortalwrt-msm89xx-msm8916-openstick-jz02v10-squashfs-system.img` 改名为 `rootfs.img`
  - 把 `immortalwrt-msm89xx-msm8916-openstick-jz02v10-squashfs-boot.img` 改名为 `boot.img`
  - `boot.img` 和 `rootfs.img` 放进解压好的 flash 目录
  - Windows 执行 `flash.bat`，Linux 执行 `./flash.sh`
  - 其它机型按型号下载替换对应文件
  - `fsg.bin`、`fsc.bin`、`modemst1.bin`、`modemst2.bin` 最好用自己机型提取的
- 后续升级：系统内在线升级，直接刷 `...-squashfs-sysupgrade.bin`
- web 在线升级没变化时，用 `flash.zip` 线刷一下最新固件即可
- 快速进 bootloader：直接重启即进入 bootloader 模式
- 系统内也可以执行：`dd if=/dev/zero of=/dev/mmcblk0p12 bs=4M sync`

## 许可证

本仓库是**聚合分发**，不同部分各自遵循原来的许可证：

| 部分 | 许可证 |
| --- | --- |
| 自有文件（`.github/workflows/`、`diy-part*.sh`、`check-patches.sh`、`config/`、`scripts/files-8916/`） | [GPL-3.0](LICENSE)（沿用上游 `xuxin1955/Actions` 的 GPL-3.0） |
| `scripts/msm89xx/`（immortalwrt / OpenWrt 源码） | GPL-2.0 为主，逐文件以 SPDX 为准，见 [LICENSE.md](scripts/msm89xx/LICENSE.md) |
| `flash.zip` 内的第三方工具与厂商镜像 | 见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) |

> GPL-2.0 与 GPL-3.0 不能合并为单一作品，所以上述两部分是**并列的独立组件**，根目录 `LICENSE` 只覆盖自有文件。

### flash.zip 里的专有镜像（建议处理）

`flash.zip` 里有几个文件**没有可再分发的授权**，公开托管有被投诉下架的风险：

| 文件 | 来源 | 替代办法 |
| --- | --- | --- |
| `aboot.bin` | 原厂固件提取 | 由 `Build_bootloader_msm8916.yml` 用 qtestsign 现编，开源可分发 |
| `hyp.mbn` `rpm.mbn` `sbl1.mbn` `tz.mbn` | 原厂固件提取 | 从你自己的设备 `dd` 出来，别用仓库里这份 |
| `fsg.bin` `fsc.bin` `modemst1.bin` `modemst2.bin` | 设备专有分区 | README 刷机步骤里的 `fastboot oem read-partition` 就是从本机读，本来就该用自己机型的 |
| `adb.exe` `fastboot.exe` `*.dll` `mke2fs.exe` 等 | Android platform-tools | 从 Google 官方 platform-tools 下载 |

`flash.sh` / `flash.bat` / `gpt_*.bin` 是本项目自己的脚本和分区表，可以保留。

想把专有文件从仓库里摘掉的话，把这几个文件删掉、在 README 里说明「首次刷机需自备」即可——`aboot.bin` 和 `lk2nd.img` 走 bootloader 工作流的产物，其余按上表自备。

## 鸣谢

- [P3TERX/Actions-OpenWrt](https://github.com/P3TERX/Actions-OpenWrt)（MIT，云编译工作流的最初模板）
- [xuxin1955/Actions](https://github.com/xuxin1955/Actions)（GPL-3.0，本仓库的直接上游）
- [GitHub Actions](https://github.com/features/actions)
- [OpenWrt](https://github.com/openwrt/openwrt)
- [immortalwrt](https://github.com/immortalwrt/immortalwrt)
- [lede](https://github.com/coolsnowwolf/lede)
- [msm8916-mainline](https://github.com/msm8916-mainline)（lk2nd / qtestsign）
