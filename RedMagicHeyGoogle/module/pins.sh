#!/system/bin/sh
# Installation and boot must agree on an exact SDK/build pair. Never mix profiles.
EA_SHA=1d76450fc418b3852610555cb9fb847b1ec91475495e23b4b3e53e6ab0afb65d
select_firmware() {
    case "$(/system/bin/getprop ro.build.version.sdk):$(/system/bin/getprop ro.build.version.incremental)" in
        36:20261020.085611)
            # 11.5.16 / Google 17.86.10.ve.arm64
            APPS_SHA=a4c9e0342761c51e88e5a4318480263d107221ef8d1cf27f04d8cbcfc783b09a
            STOCK_SHA=d7906d707bfceec5331a8477dd56ef58c2a1937787c40dd8cc84cacce744c415
            VOICE_SHA=8dfb6628ae7d7e5df2a6daf261d8f33b8e1db4054e6122fdfc7982e51199a279
            USER_SHA=b05b01a15ece3a90a2a2897fcf1e15215ddcff2787e4cdd7bbccda92e15fc131
            DENSITY_SHA=ef923264e12a1f4c2550dc4d9ed8e5d5391754dfe779758cb0127e51e533a6da
            FEATURE_SHA=9fa8c3e83d69662fe3222214e332e8d7eed9a5fa981f8728b7a0fec84d960b05
            ML_SHA=91368e4ee490c9c6eff0b94e5f78a2c91384004b17af7fdf7a5e71fc6e6195a8
            ;;
        37:20261215.171119)
            # 12.0.18 / Google 17.88.13.ve.arm64
            APPS_SHA=b02f59b1c72dadc36d2e61fa7086f2f8580f06933b7422677f208bfc521239ef
            STOCK_SHA=edebffe08db1b7190ded6d2b5126b53f25e297e190a41eeb9e44b7cb7b4856c7
            VOICE_SHA=1d33589d2b5bbc2a0145ddd834c4a461cd393892004c6d8f5098e5af7f855c85
            USER_SHA=27e898fa207a5e2bed84c15b577a3aaf7d898d3c92e328c03870ab411064eeaf
            DENSITY_SHA=dfbe5121a3da2f5d4a42aa9d583171882a4b367f5a2b8f3f8a00cab1c0b2ab6f
            FEATURE_SHA=387e69978b45a74a10ef9ca6fb9036136ccf650b032a3b9689bc12164030ab22
            ML_SHA=5ad0c15849587d57360228846da972d3bf90613f53a2310a654c77e3fa0e2b2b
            ;;
        *) return 1 ;;
    esac
}
