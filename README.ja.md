# Navo Messenger | Android・iOS・macOS・Windows 向け Telegram クライアント

[English](README.md) · [简体中文](README.zh-CN.md) · [Русский](README.ru.md) · [Español](README.es.md) · [Português](README.pt-BR.md) · [العربية](README.ar.md) · [فارسی](README.fa.md) · [Türkçe](README.tr.md) · [Bahasa Indonesia](README.id.md) · **日本語**

グループで決まったことを AI 要約でさっと確認。必要なチャットだけ自動翻訳をオンにして、仕事用とプライベート用の Telegram アカウントを切り替えられます。

## Navo Messenger をダウンロード

| プラットフォーム | ダウンロード |
| --- | --- |
| Android | [Google Play](https://play.google.com/store/apps/details?id=im.navo.app) · [APK 4.3.3 · ARM64](https://github.com/NavoMessenger/Navo/releases/download/4.3.3/navo-4.3.3%2B26102507-arm64-v8a-release.apk) |
| iPhone / iPad | [App Store](https://apps.apple.com/app/id6809187469) |
| macOS · Apple Silicon | [DMG 4.3.3](https://github.com/NavoMessenger/Navo/releases/download/4.3.3/navo-4.3.3%2B26102605-macos-arm64.dmg) |
| Windows · x64 | [インストーラー · EXE 4.2.2](https://github.com/NavoMessenger/Navo/releases/download/4.2.1/navo-4.2.2%2B26092104-windows-setup.exe) · [ZIP 4.2.2](https://github.com/NavoMessenger/Navo/releases/download/4.2.1/navo-4.2.2%2B26092104-windows.zip) |

[全リリース](https://github.com/NavoMessenger/Navo/releases) · [公式サイト](https://www.navo.im/) · [Telegram](https://navo.social/NavoMessenger)

## スマートフォンと macOS

<p align="center">
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/chats.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/chats.webp" width="23%" alt="Navo · スマートフォン · 一覧" /></a>
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/chat.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/chat.webp" width="23%" alt="Navo · スマートフォン · チャット" /></a>
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/drawer.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/drawer.webp" width="23%" alt="Navo · スマートフォン · アカウント" /></a>
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/moments.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/mobile/moments.webp" width="23%" alt="Navo · スマートフォン · モーメント" /></a>
</p>

<p align="center">
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/chat.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/chat.webp" width="31%" alt="Navo · macOS · チャット" /></a>
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/drawer.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/drawer.webp" width="31%" alt="Navo · macOS · チャットフォルダ" /></a>
  <a href="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/moments.webp"><img src="https://raw.githubusercontent.com/NavoMessenger/Navo/main/docs/images/preview/macos/moments.webp" width="31%" alt="Navo · macOS · モーメント" /></a>
</p>

<p align="center"><em>画像はイメージです。実際の画面とは異なる場合があります。</em></p>

## 未読が286件。結局、明日はどこに集合？

いつもの Telegram アカウントで Navo にログイン。AI が未読メッセージを整理して、返事を待っている人や決まったことを教えてくれます。

> **🚲 土曜サイクリング部 · 未読ダイジェストの例**
>
> **要返信**　ランチを予約するので、友達を連れてくるかどうか美咲さんに返事を。
>
> **決まったこと**　朝8時半に東門集合。橋が通行止めなので川沿いのルートに変更。
>
> **読み飛ばしても大丈夫**　ピザにパイナップルはありか、まだ議論が続いています。

## Telegram グループの AI 要約を画像で共有する

設定で AI アシスタントを有効にして、サービスを選択します。未読分のほか、過去24時間や7日間の会話も要約でき、結果を画像にして共有できます。

## 🌐 ひとつのグループに、三つの言語

サイクリングのグループだけ自動翻訳をオンに。個人チャットでは返信候補を選び、自分らしい言葉に直してから送れます。

## 🏅 初めて一緒に走った記念に

イベント用に通し番号付きのコミュニティバッジを作り、受け取りリンクをグループで共有。条件を満たしたメンバーは自分の番号のバッジをコレクションに追加できます。

## 💻 帰ってきたら仕事用のアカウントへ

アカウントを切り替え、フォルダで会話を整理。音声通話やビデオ通話もできます。パソコンでは Telegram ミニアプリを別ウィンドウで開いて、チャットと並べて使えます。

---

## ソースからビルド

Navo は Flutter と TDLib で開発された独立系の非公式 Telegram クライアントです。機能は OS やバージョンによって異なります。

[ビルドガイド](docs/BUILD.ja.md) · [GitHub Actions](https://github.com/NavoMessenger/Navo-Client/actions/workflows/release-packages.yml) · [Flutter](https://flutter.dev/) · [TDLib](https://core.telegram.org/tdlib)

[プライバシー](https://www.navo.im/privacy.html) · [利用規約](https://www.navo.im/terms.html) · [Telegram API](https://core.telegram.org/api/terms)
