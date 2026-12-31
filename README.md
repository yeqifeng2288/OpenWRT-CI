# 升级命令

```sh
curl -sSL https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade.sh | sh
```

IPQ60XX-WIFI-YES-25-LITE 固件升级命令（京东云 RE-SS-01）

```sh
curl -sSL https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade-lite.sh | sh
```

## IPQ60XX 低内存设备升级

适用于 `qualcommax/ipq60xx`，且 `/dev/mmcblk0p27` 已以读写方式挂载到 `/mnt/mmcblk0p27` 的设备。脚本按机型和内存选择最新正式固件，通常低于 1 GiB 使用 LITE，达到 1 GiB 使用普通版。

先下载脚本到路由器。

```sh
curl -fL -o /tmp/upgrade-proxy-lowmem.sh https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade-proxy-lowmem.sh
```

下载固件并检查兼容性。

```sh
sh /tmp/upgrade-proxy-lowmem.sh --check
```

确认要刷写时执行。

```sh
sh /tmp/upgrade-proxy-lowmem.sh --flash
```

启动脚本后按 `1` 或直接回车选择直连，按 `2` 使用 SOCKS5。使用代理前，请在 PassWall 开启监听 `127.0.0.1:1070` 的 SOCKS 服务。也可在运行命令末尾加 `--direct` 或 `--proxy` 跳过选择。

# OpenWRT-CI

云编译OpenWRT固件

官方版：
https://github.com/immortalwrt/immortalwrt.git

高通版：
https://github.com/VIKINGYFY/immortalwrt.git

# U-BOOT

高通版：

https://github.com/chenxin527/uboot-ipq60xx-emmc-build

https://github.com/chenxin527/uboot-ipq60xx-nand-build

https://github.com/chenxin527/uboot-ipq60xx-nor-build

联发科-全新版：

https://github.com/VIKINGYFY/UBOOT-CI/releases

联发科-官方版：

https://drive.wrt.moe/uboot/mediatek

# 固件简要说明

固件每天早上5点自动编译。

固件信息里的时间为编译开始的时间，方便核对上游源码提交时间。

MEDIATEK系列、QUALCOMMAX系列、ROCKCHIP系列、X86系列。

# 目录简要说明

workflows——自定义CI配置

Scripts——自定义脚本

Config——自定义配置

#

[![Stargazers over time](https://starchart.cc/VIKINGYFY/OpenWRT-CI.svg?variant=adaptive)](https://starchart.cc/VIKINGYFY/OpenWRT-CI)
