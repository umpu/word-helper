# Чек-лист подачи Word Helper в App Store

Актуально на декабрь 2026. Требования — по досье
`runs/2026-12-12-2315-h-store-ready/10-dossier.json`.
Пометка **[платный аккаунт]** — шаг невозможен без Apple Developer Program
(99 USD/год) и принятого соглашения.

## 0. До начала

- [ ] **Вписать два контактных поля** из `docs/app-store/metadata.md`
      (раздел «Требует человека»): Support email и App Review contact
      (имя, email, телефон). Остальные метаданные уже заполнены.
- [ ] В GitHub включены Issues — Support URL
      `https://github.com/umpu/word-helper/issues` должен открываться.
- [ ] Apple Developer Program активен, соглашение принято. **[платный аккаунт]**
- [ ] В Xcode → Settings → Accounts добавлен Apple ID с командой. **[платный аккаунт]**
- [ ] `DEVELOPMENT_TEAM` в проекте заполнен (сейчас пустой, `CODE_SIGN_STYLE = Automatic`).
- [ ] Политика доступна по HTTPS: `https://umpu.github.io/word-helper/privacy/`.

## 1. Запись приложения в App Store Connect

- [ ] My Apps → «+» → New App. **[платный аккаунт]**
- [ ] Platform: iOS; Name: `Word Helper`; Primary Language: Russian;
      Bundle ID: `com.tahoe.wordhelper`; SKU: `wordhelper-ios-1`.
- [ ] App Information: Subtitle `Офлайн-словарь EN→RU`, категории
      Reference (primary) / Education (secondary), Age Rating 4+,
      Copyright `2026 Andrei Gorbunov`.
- [ ] App Privacy: «No, we do not collect data from this app».
- [ ] Pricing: Free, доступность — нужные страны.

## 2. Сборка и архив

- [ ] Версия: `MARKETING_VERSION = 1.0.0`, `CURRENT_PROJECT_VERSION = 1`
      (номер сборки увеличивать при каждой загрузке).
- [ ] Сборка Xcode 26+ (требование с 28.04.2026, A1-1), deployment target 16.0
      (минимум iOS 13, A1-2/A1-3).
- [ ] Archive: Product → Archive (Release, устройство «Any iOS Device»).
      **[платный аккаунт]** для подписи и экспорта.
- [ ] Organizer → Distribute App → App Store Connect → Upload.
      Проверки: иконка 1024 без альфы, privacy manifest в бандле,
      `ITSAppUsesNonExemptEncryption = NO`.
- [ ] Альтернатива: `xcrun altool --upload-app -f WordHelper.ipa -t ios -u <AppleID>`
      или Transporter (A9-2).

## 3. TestFlight

- [ ] Дождаться обработки сборки в App Store Connect (A9-3).
- [ ] Внутреннее тестирование: добавить себя, проверить установку и запуск.
- [ ] Внешнее тестирование (опционально): отправить на Beta App Review.

## 4. Метаданные версии

- [ ] Promotional text, Description, Keywords — из `metadata.md`.
- [ ] Support URL, Marketing URL, Privacy Policy URL — из `metadata.md`.
- [ ] Скриншоты: `docs/app-store/screenshots/6.9/` (1320×2868, нативные).
      Обязательный набор 2026 — iPhone с Dynamic Island (1206×2622), App Store
      сам масштабирует 6.9″ (A3-3, A3-4). 6.5″ и 5.5″ — legacy-размеры,
      нужны только если заполняете их слоты.
- [ ] App Review Information: контакт + Notes из `metadata.md`;
      Sign-in required — off.

## 5. Подача

- [ ] Выбрать сборку в разделе Build, проверить, что она обработана (A9-1).
- [ ] Add for Review → Submit for Review.
- [ ] Ответить на вопросы экспортного контроля, если они появятся
      (не должны: ключ выставлен).

## 6. После ревью

- [ ] При отклонении — прочитать Resolution Center, исправить, загрузить
      новую сборку с увеличенным `CURRENT_PROJECT_VERSION`.
- [ ] Release: вручную или автоматически после одобрения.

## Что нельзя сделать без платного аккаунта

Создание записи приложения, подпись и архив под устройство, загрузка сборки,
TestFlight, подача на ревью и публикация. Всё остальное (иконка, скриншоты,
privacy manifest, метаданные, политика) подготовлено в репозитории.
