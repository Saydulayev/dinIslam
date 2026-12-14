#!/bin/bash

# Подпись файлов вопросов (Ed25519). Приложение принимает файл с GitHub, только если рядом лежит
# верная подпись (questions.json.sig), — подробности в dinIslam/Domain/Security/QuestionsSignature.swift.
#
#   scripts/sign_questions.sh keygen [ключ]          — один раз: создать закрытый ключ и напечатать
#                                                      открытый для QuestionsSignaturePolicy.publicKeyBase64
#   scripts/sign_questions.sh sign ключ файл...      — после каждой правки банка: создать файл.sig
#   scripts/sign_questions.sh verify файл...         — проверить подписи открытым ключом из приложения
#
# Закрытый ключ хранить только у себя (и резервную копию — в менеджере паролей), не в git и не на GitHub.
# Потеря ключа: новый ключ → новая версия приложения; утечка: то же самое и как можно скорее.
#
# Порядок включения: keygen → вставить открытый ключ в QuestionsSignature.swift → sign → загрузить
# questions.json.sig и questions_en.json.sig в репозиторий dinIslam-questions → выпустить приложение.
# Дальше при каждой правке банка: check_questions.py → sign → загрузить .json и .sig одним коммитом.
#
# Нужен OpenSSL 3 (на macOS: brew install openssl@3; встроенный LibreSSL не подписывает Ed25519).

set -euo pipefail

SWIFT_FILE="$(cd "$(dirname "$0")/.." && pwd)/dinIslam/Domain/Security/QuestionsSignature.swift"
# DER-заголовок открытого ключа Ed25519 (SubjectPublicKeyInfo), за ним 32 байта ключа
SPKI_PREFIX='\x30\x2a\x30\x05\x06\x03\x2b\x65\x70\x03\x21\x00'

find_openssl() {
    for candidate in "${OPENSSL:-}" openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
        if [ -n "$candidate" ] && command -v "$candidate" >/dev/null 2>&1 \
            && "$candidate" version 2>/dev/null | grep -q '^OpenSSL 3'; then
            echo "$candidate"
            return
        fi
    done
    echo "❌ Нужен OpenSSL 3: brew install openssl@3 (или укажите путь в переменной OPENSSL)" >&2
    exit 1
}

usage() {
    sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
}

[ $# -ge 1 ] || usage
OPENSSL_BIN="$(find_openssl)"
command="$1"
shift

case "$command" in
    keygen)
        key="${1:-questions-signing.key}"
        if [ -e "$key" ]; then
            echo "❌ $key уже существует — не перезаписываю" >&2
            exit 1
        fi
        (umask 077 && "$OPENSSL_BIN" genpkey -algorithm ed25519 -out "$key")
        public_key="$("$OPENSSL_BIN" pkey -in "$key" -pubout -outform DER | tail -c 32 | "$OPENSSL_BIN" base64 -A)"
        echo "✅ Закрытый ключ: $key (храните у себя, не в git)"
        echo "Открытый ключ для QuestionsSignaturePolicy.publicKeyBase64:"
        echo "    static let publicKeyBase64: String? = \"$public_key\""
        ;;
    sign)
        [ $# -ge 2 ] || usage
        key="$1"
        shift
        for file in "$@"; do
            "$OPENSSL_BIN" pkeyutl -sign -rawin -inkey "$key" -in "$file" | "$OPENSSL_BIN" base64 -A > "$file.sig"
            echo "" >> "$file.sig"
            echo "✅ $file.sig"
        done
        ;;
    verify)
        [ $# -ge 1 ] || usage
        public_key="$(sed -n 's/.*static let publicKeyBase64: String? = "\([^"]*\)".*/\1/p' "$SWIFT_FILE")"
        if [ -z "$public_key" ]; then
            echo "❌ В $SWIFT_FILE не задан publicKeyBase64" >&2
            exit 1
        fi
        tmp="$(mktemp -d)"
        trap 'rm -rf "$tmp"' EXIT
        { printf "$SPKI_PREFIX"; echo "$public_key" | "$OPENSSL_BIN" base64 -d -A; } > "$tmp/public.der"
        status=0
        for file in "$@"; do
            tr -d ' \n\r' < "$file.sig" | "$OPENSSL_BIN" base64 -d -A > "$tmp/signature"
            if "$OPENSSL_BIN" pkeyutl -verify -rawin -pubin -keyform DER -inkey "$tmp/public.der" \
                -in "$file" -sigfile "$tmp/signature" >/dev/null 2>&1; then
                echo "✅ $file: подпись верна"
            else
                echo "❌ $file: подпись неверна или отсутствует"
                status=1
            fi
        done
        exit $status
        ;;
    *)
        usage
        ;;
esac
