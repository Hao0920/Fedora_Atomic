# stage 6/7: Rime data layer — 白霜 schemas + 万象 LTS model.
#
# The input method itself (fcitx5, fcitx5-rime, librime-octagram) is installed
# by the desktop stage. This stage only lays down data under
# /usr/share/rime-data, which is librime's shared_data_dir: librime resolves
# resources in the user directory first and falls back to shared, so schemas,
# dictionaries, the *.custom.yaml patches and the language model work without
# anything being copied into $HOME. A user's own rime_frost.custom.yaml still
# wins over these.
#
# Sources follow upstream releases on every build:
#   白霜拼音   rime-frost latest          rime-frost-schemas.zip
#   万象模型   rime-wanxiang-data LTS      wanxiang-lts-zh-hans.gram
#
# The 万象 URL must name the LTS tag explicitly: latest points at
# dict-nightly, which does not carry this .gram (404), so latest/download
# cannot be used here.

ARG BASE
FROM ${BASE}

ARG RIME_DIR=/usr/share/rime-data
ARG RIME_FROST_URL=https://github.com/gaboolic/rime-frost/releases/latest/download/rime-frost-schemas.zip
ARG WANXIANG_URL=https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram

RUN set -eux; \
    dnf5 -y install curl unzip; \
    dnf5 -y clean all; \
    mkdir -p "$RIME_DIR"; \
    curl -fL --retry 5 --retry-delay 5 --max-time 600 \
      -o /tmp/rime-schemas.zip "$RIME_FROST_URL"; \
    sha256sum /tmp/rime-schemas.zip; \
    unzip -q -o /tmp/rime-schemas.zip -d "$RIME_DIR"; \
    rm -f /tmp/rime-schemas.zip; \
    curl -fL --retry 5 --retry-delay 5 --max-time 1800 \
      -o "$RIME_DIR/wanxiang-lts-zh-hans.gram" "$WANXIANG_URL"; \
    sha256sum "$RIME_DIR/wanxiang-lts-zh-hans.gram"; \
    test -s "$RIME_DIR/wanxiang-lts-zh-hans.gram"; \
    if rpm -q unzip >/dev/null 2>&1; then \
        rpm -e --nodeps unzip; \
    fi; \
    dnf5 -y clean all; \
    rm -f /var/log/dnf5.log* /var/log/dnf.log* /var/log/hawkey.log* \
      /var/log/akmods/akmods.log*; \
    rm -rf /tmp/* /var/tmp/* /var/cache/* /var/lib/dnf

# ---- 万象语言模型 patch ----------------------------------------------------
# 白霜拼音 README「语言模型」一节给的参数，只把 language 从 zh-moqi（墨奇小
# 模型）换成万象 LTS；non_collocation_penalty 保持 -4，那是按白霜词库调的，
# 万象自己的 -6/-14/-18 是按万象词库调的，两套词库结构不同，混用会互相打架。
#
# 写进全拼和四种双拼（自然码 / 小鹤 / 微软 / 搜狗）；其余方案（九键、笔画、
# 五笔、注音等）不接模型，它们本来也不是整句输入。
#
# 想自己调参数：把对应的 *.custom.yaml 复制到
# ~/.local/share/fcitx5/rime/ 再改，用户目录里的同名文件优先级更高。
RUN set -eux; \
    for id in rime_frost rime_frost_double_pinyin \
              rime_frost_double_pinyin_flypy rime_frost_double_pinyin_mspy \
              rime_frost_double_pinyin_sogou; do \
      printf '%s\n' \
        'patch:' \
        '  grammar:' \
        '    language: wanxiang-lts-zh-hans' \
        '    collocation_max_length: 5' \
        '    collocation_min_length: 2' \
        '    collocation_penalty: -14' \
        '    non_collocation_penalty: -4' \
        '    weak_collocation_penalty: -100' \
        '  translator/contextual_suggestions: true' \
        '  translator/max_homophones: 4' \
        '  translator/max_homographs: 2' \
        > "$RIME_DIR/$id.custom.yaml"; \
      test -s "$RIME_DIR/$id.custom.yaml"; \
    done; \
    test -n "$(find "$RIME_DIR" -maxdepth 1 -name '*.schema.yaml' -print -quit)"
