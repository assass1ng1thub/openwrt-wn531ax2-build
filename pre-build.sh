name: Build latest OpenWrt release for Wavlink WL-WN531AX2

on:
  workflow_dispatch:
    inputs:
      release_tag:
        description: 'OpenWrt tag (e.g. v25.12.6) or "latest" for newest stable release'
        required: true
        default: 'latest'
  schedule:
    - cron: '0 3 * * 1'

jobs:
  build:
    runs-on: ubuntu-24.04

    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Load variables.env
        run: |
          if [[ -f variables.env ]]; then
            sed -i 's/\r$//g' variables.env
            set -a
            source variables.env
            set +a
            grep -E '^[A-Za-z_][A-Za-z0-9_]*=' variables.env >> "$GITHUB_ENV"
          fi

      - name: Maximize build space
        run: |
          sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
          df -h

      - name: Install build dependencies
        run: |
          sudo apt-get update
          sudo apt-get install -y build-essential clang flex bison g++ gawk \
            gcc-multilib g++-multilib gettext git libncurses5-dev libssl-dev \
            python3-setuptools rsync swig unzip zlib1g-dev file wget curl zstd

      - name: Determine latest OpenWrt stable release tag
        id: tag
        run: |
          INPUT_TAG="${{ github.event.inputs.release_tag || 'latest' }}"
          if [ "$INPUT_TAG" = "latest" ]; then
            TAG=$(git ls-remote --tags --refs https://github.com/openwrt/openwrt.git 'v[0-9]*.[0-9]*.*' \
              | awk -F/ '{print $NF}' \
              | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
              | sort -V \
              | tail -n 1)
          else
            TAG="$INPUT_TAG"
          fi
          echo "Using OpenWrt tag: $TAG"
          echo "version=$TAG" >> "$GITHUB_OUTPUT"

      - name: Clone OpenWrt at release tag
        run: |
          git clone --depth 1 --branch "${{ steps.tag.outputs.version }}" https://github.com/openwrt/openwrt.git openwrt

      - name: Apply WL-WN531AX2 support (PR #27076)
        working-directory: openwrt
        run: |
          if ! grep -q "wavlink_wl-wn531ax2" target/linux/ramips/image/mt7621.mk; then
            git config user.name "GitHub Actions"
            git config user.email "actions@github.com"
            git fetch --depth 2 https://github.com/openwrt/openwrt.git pull/27076/head
            git diff FETCH_HEAD~1 FETCH_HEAD > /tmp/pr27076.patch
            git apply /tmp/pr27076.patch
            git add target/linux/ramips/dts/mt7621_wavlink_wl-wn531ax2.dts target/linux/ramips/image/mt7621.mk
            git commit -m "ramips: add support for Wavlink WL-WN531AX2"
          fi

      - name: Configure feeds (release pins + AmneziaWG)
        working-directory: openwrt
        run: |
          cp feeds.conf.default feeds.conf
          # Убедимся, что фид luci включен (он есть по умолчанию, но на всякий случай)
          grep -q "src-git luci" feeds.conf || echo "src-git luci https://github.com/openwrt/luci.git" >> feeds.conf
          # Добавляем фид amneziawg
          echo "src-git amneziawg https://github.com/2Grey/awg-openwrt.git" >> feeds.conf
          ./scripts/feeds update -a
          ./scripts/feeds install -a
          # Устанавливаем пакеты amneziawg (если они есть в фиде)
          ./scripts/feeds install -p amneziawg -f kmod-amneziawg amneziawg-tools luci-proto-amneziawg || true
          # Проверяем, что пакеты локализации доступны
          ./scripts/feeds install -a luci-i18n-base-ru luci-i18n-ksmbd-ru || true

      - name: Run pre-build.sh
        run: |
          if [[ -f pre-build.sh ]]; then
            sed -i 's/\r$//g' pre-build.sh
            bash pre-build.sh
          fi

      - name: Apply packages.config
        working-directory: openwrt
        run: |
          test -f ../packages.config || { echo "packages.config not found in repository root"; exit 1; }
          sed -i 's/\r$//g' ../packages.config
          cp ../packages.config .config
          # Принудительно включаем пакеты локализации перед defconfig
          echo "CONFIG_PACKAGE_luci-i18n-base-ru=y" >> .config
          echo "CONFIG_PACKAGE_luci-i18n-ksmbd-ru=y" >> .config
          make defconfig
          # Проверяем, что пакеты не удалены
          grep -E "CONFIG_PACKAGE_luci-i18n-(base|ksmbd)-ru=y" .config || echo "WARNING: Localization packages were removed by defconfig!"

      - name: Download sources
        working-directory: openwrt
        run: make download -j$(nproc)

      - name: Build 16MB firmware
        working-directory: openwrt
        run: |
          make -j$(nproc)
          mkdir -p ../out-16m
          cp bin/targets/ramips/mt7621/*wavlink_wl-wn531ax2* ../out-16m/
          cp bin/targets/ramips/mt7621/sha256sums ../out-16m/

      - name: Patch and build 32MB firmware
        working-directory: openwrt
        run: |
          sed -i 's/spi-max-frequency = <10000000>;/spi-max-frequency = <25000000>;/' target/linux/ramips/dts/mt7621_wavlink_wl-wn531ax2.dts
          sed -i 's/reg = <0x90000 0xf70000>;/reg = <0x90000 0x1f70000>;/' target/linux/ramips/dts/mt7621_wavlink_wl-wn531ax2.dts
          sed -i 's/IMAGE_SIZE := 15808k/IMAGE_SIZE := 32192k/' target/linux/ramips/image/mt7621.mk
          make target/linux/compile -j$(nproc)
          make target/linux/install -j$(nproc)
          mkdir -p ../out-32m
          cp bin/targets/ramips/mt7621/*wavlink_wl-wn531ax2* ../out-32m/
          cp bin/targets/ramips/mt7621/sha256sums ../out-32m/

      - name: Upload 16MB firmware artifacts
        uses: actions/upload-artifact@v4
        with:
          name: openwrt-${{ steps.tag.outputs.version }}-wavlink-wl-wn531ax2-16m
          path: out-16m/*
          retention-days: 30

      - name: Upload 32MB firmware artifacts
        uses: actions/upload-artifact@v4
        with:
          name: openwrt-${{ steps.tag.outputs.version }}-wavlink-wl-wn531ax2-32m
          path: out-32m/*
          retention-days: 30
