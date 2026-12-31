# 升级命令

```sh
curl -sSL https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade.sh | sh
```

IPQ60XX-WIFI-YES-25-LITE 固件升级命令（京东云 RE-SS-01）

```sh
curl -sSL https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade-lite.sh | sh
```

IPQ60XX 低内存设备升级命令

```sh
curl -fsSL https://raw.githubusercontent.com/yeqifeng2288/OpenWRT-CI/main/upgrade-proxy-lowmem.sh -o /tmp/upgrade-proxy-lowmem.sh && sh /tmp/upgrade-proxy-lowmem.sh --flash
```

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
