**Which names `LoomApp` lacks, per app file.** App `loom` 4e9e25f06, Loom `rust` 1cea616da; app sources without tests.
By the names of types and functions of the engine found in each file. **Nothing is compiled**: a member from an extension can still hold a file.
Script: `missing-names.py`; every file with its missing names: `missing-names.tsv`.

**1109 files import `LoomCore` or `LoomUI`**, in 82 packages or folders.

- **146 files name nothing that `LoomApp` lacks on today's pin** (6458d6b34): ChatUI 35, WalletUI 17, PeerInfoUI 12, NewsUI 10, CallsUI 8, ChatCore 8, LoomTelegramAPI 8, StarsUI 8, +25 more.
- 45 more with the names that are on `rust` and come with the next pin: ChatUI 10, AIAssistantUI 4, PeerInfoUI 3, StoriesUI 3, ChatInputPanel 2, ChatMessageContent 2, +17 more.
- 8 more with `LoomHost` and `LoomFontWeight`: SettingsHooksInstall, CallWindowTransition, LockdownDialogsHooks, DocumentCanvasView+MediaBlocks, MediaControls, ColorAndFont, StyleSheet, SettingsAppActions.

## One name that frees files alone

"Alone" = files where it is the only missing name; "in all" = files that use it.

| name | alone | in all | the alone files, by package |
|---|---:|---:|---|
| `LoomView` | 57 | 306 | ChatUI 11, FeatureScreensUI 4, ChatListUI 3, LoomApps 3, +28 more |
| `LoomCoreTextBackend` | 32 | 90 | ChatUI 12, ChatCore 6, ChatMessageContent 4, NewsUI 3, +4 more |
| `ContextMenuItem` | 28 | 76 | ChatUI 10, ChatListUI 5, ChatCore 2, StarsUI 2, +8 more |
| `LoomSpinnerBinding` | 13 | 33 | ChatUI 5, ChatCore 3, WalletUI 3, ChatListUI 1, +1 more |
| `LoomScreenHost` | 12 | 85 | ChatListUI 3, ChatCore 2, SettingsUI 2, AppWiring 1, +4 more |
| `delay` | 11 | 53 | ChatUI 3, FeatureScreensUI 2, AvatarEditorUI 1, ChatCore 1, +4 more |
| `LoomImage` | 9 | 52 | AIAssistantUI 2, ChatListUI 1, DataUsageUI 1, FeatureNavigation 1, +4 more |
| `LoomPictureDrawing` | 9 | 28 | TelegramMediaImages 3, AIAssistantUI 2, TelegramTheme 2, OnDeviceSpeech 1, +1 more |
| `LoomHostTextLayout` | 8 | 41 | ChatUI 6, ChatCore 1, InputTextView 1 |
| `LoomHost` | 6 | 91 | RichTextEditorViews 2, Telegram-Mac 1, CallVideoLayer 1, LockdownMode 1, +1 more |
| `LoomTheme` | 5 | 139 | Telegram-Mac 2, ChatInputPanel 1, InputDataUI 1, LoomWidgets 1 |
| `LoomImagePipeline` | 5 | 32 | Telegram-Mac 1, PeerMediaUI 1, StarsUI 1, TelegramCoreBackend 1, +1 more |
| `LoomNavigationHost` | 5 | 56 | AIAssistantUI 1, ChatCore 1, ChatHistoryModel 1, ChatUI 1, +1 more |
| `TextViewFormattedDateData` | 5 | 20 | InputTextView 2, ChatCore 1, ChatModeTypes 1, InputView 1 |
| `LoomModalMorphContext` | 4 | 20 | StarsUI 2, AppWiring 1, StoriesUI 1 |
| `LoomUIContext` | 4 | 65 | InputDataUI 1, InputTextView 1, PeerInfoUI 1, TelegramHost 1 |
| `LoomPicture` | 4 | 8 | TelegramMediaImages 4 |
| `TransformImageResult` | 3 | 11 | AvatarEditorUI 1, NewsUI 1, SettingsUI 1 |
| `InteractionContentViewProtocol` | 3 | 12 | ChatListUI 1, ChatModeTypes 1, GalleryUI 1 |
| `LoomListOp` | 3 | 4 | LoomTelegramAPI 3 |

## Opening names one after another

Each step takes the one or two names that complete the most files per name, after the steps above it.

| step | names | files freed | in all so far |
|---:|---|---:|---:|
| 1 | `LoomView` | 58 | 257 |
| 2 | `LoomCoreTextBackend` | 33 | 290 |
| 3 | `ContextMenuItem` | 30 | 320 |
| 4 | `LoomSpinnerBinding` | 18 | 338 |
| 5 | `delay` | 17 | 355 |
| 6 | `LoomNavigationHost` + `LoomScreenHost` | 31 | 386 |
| 7 | `LoomImage` | 13 | 399 |
| 8 | `LoomPictureDrawing` | 12 | 411 |
| 9 | `LoomHostTextLayout` | 12 | 423 |
| 10 | `LoomTheme` + `LoomUIContext` | 23 | 446 |
| 11 | `LoomPresentationHost` | 10 | 456 |
| 12 | `LoomImagePipeline` | 9 | 465 |
| 13 | `LoomHostedLayer` + `LoomMediaSlot` | 18 | 483 |
| 14 | `LoomHostedControl` + `LoomNativeControl` | 19 | 502 |
| 15 | `TextSystem` + `TextViewFormattedDateData` | 13 | 515 |
| 16 | `LoomHostText` | 7 | 522 |
| 17 | `LoomNativeControlFactory` | 7 | 529 |
| 18 | `InteractionContentAnchor` | 7 | 536 |

After these steps 573 files still miss something, most of them several names at once.

## Reading it

- `LoomView` is the old view itself: those files leave with the `loomView` conversion and the direct page, not with a name.
- `LoomSpinnerBinding`, `delay`, `ContextMenuItem`, `LoomCoreTextBackend` are the largest groups that a name alone would open.
- A name here is a type or function to be named in `LoomApp` as it is; some are declared in `LoomUI`, which `LoomApp` does not see, so they would have to move first.

AI-assisted.
