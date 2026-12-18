# Switcher

macOS の画面を常時バックグラウンドでバッファリングし、メニューバーアイコンのクリックまたはショートカットキーひとつで**直前の数秒間（デフォルト30秒）**を即座に動画として保存できるメニューバーアプリです。

## 主な機能

- **常時リングバッファ録画**: `ScreenCaptureKit` と `VideoToolbox`（ハードウェア H.264 / HEVC エンコード）を使用し、メモリ上のリングバッファへ低負荷で常時録画します。
- **ワンクリック / ショートカットで即座に書き出し**:
  - メニューバーのアイコンを**左クリック**して即保存（設定でメニュー表示に変更可能）
  - グローバルショートカット（デフォルト: `⌃⇧S`）でどのアプリの使用中でも即保存（設定画面から任意のキーに変更可能）
  - 保存時は再エンコードなしのパススルー書き出し（`.mp4` + AAC 音声）で高速保存
- **長さの柔軟な調整**: 5秒〜300秒（5分）の間で自由に設定可能。メニューバーから `15秒 / 30秒 / 45秒 / 60秒 / 2分 / 5分` のプリセットをすぐ切り替えられます。
- **保存通知 HUD**: 画面左上にサムネイル付き通知を表示し、クリックで Finder でファイルを表示できます。
- **システムオーディオ対応**: 映像とあわせてシステム音声も同時にバッファリング・保存できます。

## 動作環境

- macOS 14.0 (Sonoma) 以降
- Xcode 16 以降（ビルド時）

## 使い方

1. アプリを起動します（メニューバーに常駐します）。
2. 初回起動時に**画面収録（画面とシステムオーディオの録音）**の許可が求められた場合は、**システム設定 → プライバシーとセキュリティ → 画面とシステムオーディオの録音** で **Switcher** を許可してください。
3. 常時バッファリングが開始されたら、以下のいずれかで直前の動画を保存できます：
   - メニューバーの Switcher アイコンを左クリック
   - 設定したキーボードショートカット（初期設定: `⌃⇧S`）を押す
   - アイコンを右クリックして「直前の30sを保存」を選択
4. 動画はデフォルトで `~/Movies/Switcher/Switcher_YYYY-MM-DD_HH-mm-ss.mp4` に保存されます。

## 設定項目

メニューバーアイコンを右クリック → **設定...**（`⌘,`）から以下を変更できます。

- **一般**
  - キーボードショートカットの録音・リセット
  - メニューバー左クリック時の動作（即保存 / メニューを開く）
  - クリップの長さ（5秒〜300秒、プリセット選択）
  - 保存先フォルダの変更
  - 保存時の HUD 通知表示 / スクリーンショットへの HUD 表示有無
  - 保存時のサウンド再生
  - 起動時の自動キャプチャ開始 / ログイン時に起動
- **録画**
  - 現在のバッファ時間・使用メモリ量の確認、一時停止 / 再開
  - 録画対象ディスプレイの選択
  - 解像度（ネイティブ / 1440p / 1080p / 720p）
  - フレームレート（30 fps / 60 fps）
  - ビデオコーデック（H.264 / HEVC）
  - システムオーディオの収録 / マウスカーソル表示のオン・オフ

## ビルド・テスト方法

### Xcode で開く

`Switcher.xcodeproj` を Xcode で開いて `⌘R` でビルド・実行できます。

### コマンドラインからテストを実行

```bash
xcodebuild test \
  -project Switcher.xcodeproj \
  -scheme Switcher \
  -destination 'platform=macOS,arch=arm64'
```

## プロジェクト構成

```text
Switcher/
├── App/
│   └── SwitcherApp.swift            # アプリエントリポイント・HUD/ショートカット連携
├── Capture/
│   ├── ScreenCaptureManager.swift   # ScreenCaptureKit ストリーム管理
│   ├── VideoEncoder.swift           # VideoToolbox リアルタイムエンコーダ
│   ├── RollingMediaBuffer.swift     # キーフレーム基準のリングバッファ
│   └── ClipExporter.swift           # AVAssetWriter による MP4 書き出し・サムネイル生成
├── Hotkeys/
│   └── GlobalHotKeyManager.swift    # Carbon API によるグローバルショートカット管理
├── Models/
│   └── AppSettings.swift            # 設定モデル・UserDefaults 永続化
├── Resources/
│   ├── AppIcon.icon                 # アプリアイコン
│   ├── Assets.xcassets              # 画像アセット（HUD バッジなど）
│   ├── Info.plist
│   ├── InfoPlist.xcstrings          # Info.plist ローカライズ（en / ja）
│   ├── Localizable.xcstrings        # UI ローカライズ（en / ja）
│   └── Switcher.entitlements
└── UI/
    ├── CaptureHUDView.swift         # 保存完了 / エラー通知 HUD パネル
    ├── SettingsView.swift           # 設定画面
    ├── ShortcutRecorderView.swift   # ショートカット入力 UI
    └── StatusBarController.swift    # メニューバーアイコン・メニュー構築
SwitcherTests/                       # ユニットテスト・パイプライン結合テスト
```
