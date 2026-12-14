#!/bin/bash

# Обновление встроенных в приложение файлов вопросов из репозитория dinIslam-questions.
# Использование: ./update_local_questions.sh
#
# Файлы скачиваются во временную папку и заменяют встроенные, только если:
#   - загрузка прошла без ошибки HTTP (страница «404: Not Found» не попадёт в приложение);
#   - scripts/check_questions.py не нашёл ошибок (с --previous: id вопросов не сменились);
#   - подписи верны, если в приложении задан ключ (scripts/sign_questions.sh).
# Иначе встроенные файлы остаются как были. Тексты вопросов скрипт не меняет.

set -euo pipefail

cd "$(dirname "$0")"

GITHUB_BASE_URL="https://raw.githubusercontent.com/Saydulayev/dinIslam-questions/main"
LOCAL_RESOURCES_DIR="dinIslam/Resources"
CHECKER="scripts/check_questions.py"
FILES=("questions.json" "questions_en.json")

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "📥 Загружаем вопросы с GitHub..."
for filename in "${FILES[@]}"; do
    if ! curl -fsSL --max-time 60 --max-filesize 20000000 -o "${TMP_DIR}/${filename}" "${GITHUB_BASE_URL}/${filename}"; then
        echo "❌ Не удалось загрузить ${filename} — встроенные файлы не изменены"
        exit 1
    fi
done

# Если в приложении задан ключ подписи — подписи тоже должны быть верными (scripts/sign_questions.sh)
if grep -q 'static let publicKeyBase64: String? = "' dinIslam/Domain/Security/QuestionsSignature.swift; then
    echo "🔏 Проверяем подписи..."
    for filename in "${FILES[@]}"; do
        if ! curl -fsSL --max-time 60 --max-filesize 10000 -o "${TMP_DIR}/${filename}.sig" "${GITHUB_BASE_URL}/${filename}.sig"; then
            echo "❌ Нет подписи ${filename}.sig — встроенные файлы не изменены"
            exit 1
        fi
    done
    if ! scripts/sign_questions.sh verify "${TMP_DIR}/${FILES[0]}" "${TMP_DIR}/${FILES[1]}"; then
        echo "❌ Подпись неверна — встроенные файлы не изменены"
        exit 1
    fi
fi

echo "🔍 Проверяем загруженные файлы..."
for filename in "${FILES[@]}"; do
    previous="${LOCAL_RESOURCES_DIR}/${filename}"
    # Без пустого массива: в bash 3.2 (macOS) "${args[@]}" при set -u — ошибка
    if [ -f "$previous" ]; then
        check_command=(python3 "$CHECKER" --previous "$previous" "${TMP_DIR}/${filename}")
    else
        check_command=(python3 "$CHECKER" "${TMP_DIR}/${filename}")
    fi
    if ! "${check_command[@]}"; then
        echo "❌ ${filename}: проверка нашла ошибки — встроенные файлы не изменены"
        exit 1
    fi
done

# Оба языка вместе: id и правильные ответы должны совпадать между файлами
if ! python3 "$CHECKER" "${TMP_DIR}/${FILES[0]}" "${TMP_DIR}/${FILES[1]}"; then
    echo "❌ Файлы языков не согласованы — встроенные файлы не изменены"
    exit 1
fi

for filename in "${FILES[@]}"; do
    target="${LOCAL_RESOURCES_DIR}/${filename}"
    if [ -f "$target" ] && cmp -s "${TMP_DIR}/${filename}" "$target"; then
        echo "✅ ${filename} уже актуален"
    else
        mv "${TMP_DIR}/${filename}" "$target"
        echo "✅ ${filename} обновлён"
    fi
done

echo "🎉 Готово. Проверьте изменения: git diff --stat ${LOCAL_RESOURCES_DIR}"
