# 第四阶段：SFTP 文件管理增强 — 实施计划与交付记录

基线 `main` @ `b274112`（阶段三收口）；分支 `feat/phase4-sftp`。
范围：`Foundation/TamioModule`（文件传输共享层）与 `Application/TamioMobile`（iOS / iPadOS Files 界面）。
`Application/Tamio`（macOS）本阶段仅为一处 `switch` 补 `.paused` 文案以保证可编译，无新功能。

图例：✅ 已交付并有单测；🟡 部分交付；❌ 未做。

## 原则

- 复用现有 `TransferQueue` / `FileBrowser` / `FileTransferContext` 的原子写（临时文件 + rename）与
  SHA-256 冲突检测，不另起一套传输栈。
- 所有远程命令的参数先校验（文件名不含 `/`、`..`、换行；用户名白名单；权限 0…07777），
  再用 `ShellQuote.single` 转义，禁止命令注入。
- 缺失 / 无权限 / 失败必须如实显示（`RemoteCommandOutput.exitCode` 缺省不是成功）。
- 不新增 AI；不复制 ServerBox（AGPL）代码；只改 iOS/iPadOS + Foundation。

## 交付表

| 需求 | 实现 | 文件 | 测试 | 状态 |
|---|---|---|---|---|
| 暂停 / 恢复 | `TransferJob.State` 新增 `.paused`；`TransferQueue.pause(_:)` / `resume(_:)`；`ContinueFlag.pause()/reset()` 不当作取消，`run()` 结束按 `isPaused` 落 `.paused`；iOS 队列行加 Pause / Resume 按钮与 Paused 徽标 | `FileTransfer/TransferQueue.swift`、`TamioMobile/.../FileTransferView.swift` | `Phase4FileToolsTests.testUploadResume*`（决策逻辑）；本地 `ios-build` | ✅ |
| 上传断点续传 | 常规文件统一先写到隐藏兄弟文件 `.<name>.tamio-part`，全部到齐才 rename；`UploadResume.decide(record:localSize:localModificationTime:remotePartSize:)` 决定 `fresh` / `resume(offset)`（仅当本地大小与 mtime 未变且 part ≤ 本地大小）；`makeRemainder` 截取剩余字节上传成 `.tamio-rest-*` 再 `cat >> part` 合并；状态账本 `UploadResumeStore`（Application Support/upload-resume.json，最多 50 条，7 天 prune）；上传中断/暂停后重试从远程 part 大小续传 | `FileTransfer/UploadResume.swift`、`TransferQueue.swift`（`uploadRegularFile`） | `testUploadResumeDecision`、`testUploadResumeRemainderCopiesFromOffset`、`testUploadResumeStoreRoundTripAndPrune` | ✅ |
| 远程搜索 | 目录内过滤沿用 `MobileFilePaneModel.filter`，新增 `RemoteFileSearch.matches`（子串 / `*` `?` 通配，大小写与变音不敏感）；「Search Subfolders…」用 `find <root> -maxdepth N -iname '*q*' -print`（去掉 glob 元字符并转义）；`parseFindOutput` 去重保序、上限 200；结果点开跳到父目录并填过滤词 | `FileTransfer/RemoteFileSearch.swift`、`FileTransferView.swift`、`RemoteFileToolsView.swift` | `testSearchMatchesSubstringAndWildcards`、`testFindCommandQuotesRootAndStripsGlobCharacters`、`testFindOutputParsesDeduplicatesAndKeepsOrder` | ✅ |
| 远程收藏夹 | 按服务器 UUID 存 Application Support `remote-favorites.json`：`RemoteFavoritesStore.add/remove/toggle/favorites/isFavorite`，路径规范化（去尾斜杠）、同路径去重、改标签保留 id；界面：省略号菜单「Add / Remove from Favorites」「Favorites」子菜单、目录行菜单收藏 | `FileTransfer/RemoteFavorites.swift`、`FileTransferView.swift` | `testFavoritesPersistPerServerAndDeduplicate` | ✅ |
| 权限 & 所有者 | `RemoteFilePermissions.parse/octal/symbolic/parseSymbolic/set`；`RemoteFileAttributeCommands.chmod/chown` 白名单校验（用户名 1…32 位 `[A-Za-z0-9_.-]`、不能 `-` 开头；mode ≤ 07777）；`RemoteBrowser.setPermissions`（先 SFTP setstat，退回 chmod）与 `changeOwner`（chown，返回命令 stderr）；iOS 权限编辑器：八进制输入 + Owner/Group/Other × R/W/X 开关 + 符号预览 + 属主/属组表单，成功/失败回显 | `FileTransfer/RemoteFilePermissions.swift`、`FileBrowser.swift`、`RemoteFileToolsView.swift`（`RemoteFileAttributesSheet`） | `testPermissionParsingAndToggles`、`testSymbolicParseAndValidation`、`testChmodChownCommandsValidateInput` | ✅ |
| 远程压缩 / 解压 | `RemoteArchiveFormat`（zip / tar.gz / tar.bz2 / tar.xz，含 .tgz/.tbz2/.txz 识别）；`RemoteArchiveCommands.compress`（zip -r / tar -c(z/j/J)f，`cd` 或 `-C`，参数单引号转义，名字禁止 `/`、`..`）；`extract` 默认不覆盖（`unzip -n` / `tar -xk…`），可选 `overwrite`；压缩前选格式与名字，解压前二次确认；失败显示命令 stderr | `FileTransfer/RemoteArchive.swift`、`RemoteFileToolsView.swift`（`RemoteArchiveSheet`）、`FileTransferView.swift` | `testArchiveDetectionCoversTheSupportedFormats`、`testCompressQuotesNamesAndRejectsTraversal`、`testExtractCommandsKeepExistingFilesUnlessOverwriting` | ✅ |
| 富媒体 & Markdown 预览 | `RemotePreviewKind.detect(name:)` 按扩展名分类；`FileTransferContext.downloadForPreview` 下载到临时目录；`RemoteFilePreviewView`：图片 `UIImage`、PDF `PDFKit.PDFView`、音视频 `AVKit.VideoPlayer`、Markdown `AttributedString(markdown:)` 原生渲染；不支持的类型提示改用编辑器 | `FileTransfer/RemoteArchive.swift`（`RemotePreviewKind`）、`FileTransfer/FileTransferContext+Preview.swift`、`RemoteFilePreviewView.swift` | `testPreviewKindByExtension` | ✅ |
| 在线编辑增强 | `writeTextDocument(..., backup:)`：保存前 `cp -p -- path path.bak`（失败则拒存并报错，不提示成功）；编辑器菜单开关「Create .bak backup before saving」；查找/替换条（匹配数、Replace All、字面量替换 `TextFindReplace`）；行号沿用 Runestone `showLineNumbers = true` | `FileTransfer/FileTransferContext+Editing.swift`、`FileTransfer/TextFindReplace.swift`、`RemoteFileEditorView.swift` | `testFindReplaceCountsAndReplacesLiterally`、`testChmodChownCommandsValidateInput`（backup 命令） | ✅ |
| iOS 分享 / 拖拽 | 行菜单「Share…」先 `downloadForPreview` 再 `UIActivityViewController`；`MobileFileRow.draggable(entry.path)` + 列表 `.dropDestination(for: String.self)` 拖到另一窗格即走既有 `onTransfer`（上传/下载/转存）；文件 App 集成沿用既有 `UIBridge.openFileContainer()` | `FileTransferView.swift`、`RemoteFileToolsView.swift`（`RemoteFileShare`） | 本地 `ios-build` | ✅ |
| FileProvider Extension | 评估：需要独立 Extension target、App Group 容器、主 App 与 Extension 共享 SFTP 凭据（Keychain access group），且 iOS 对 FileProvider 的域名注册/签名有额外要求；本阶段**不做**，作为已知限制记录 | — | — | ❌（评估） |

## 复用的既有能力（未重复开发）

- 原子写：`FileTransferContext+Editing.writeTextDocument` 的临时文件 + rename 路径（本阶段只在前面插入可选 `.bak`，成功后才返回）。
- SHA-256 冲突检测：`RemoteTextDocument.sha256Digest` 与 `writeTextDocument(expected:force:)` 保持不变。
- 冲突命名：`TransferPlacement.place` / `freeName` 原样用于上传、下载、转存。
- 分块下载续传：`ChunkedDownloadPlan` / `PartialDownloadManifest` 原样保留；暂停后的下载同样凭 manifest 续传。

## 已知限制

- 续传只对单个常规文件生效；目录仍按原递归上传逻辑（重试整目录）。
- 解压依赖服务器自带 `unzip` / `tar`；缺失时显示命令原始 stderr，不静默。
- 预览先把整个文件下载到临时目录（大文件会有等待与磁盘占用），无流式预览。
- 拖拽是 App 内窗格间拖拽（path 字符串）；不涉及系统文件 App 的跨 App 拖放。
- FileProvider 集成未做（见上）。

## 测试

`Foundation/TamioModule/Tests/TamioModuleTests/Phase4FileToolsTests.swift`（16 个用例）覆盖：
搜索匹配/命令引用/输出解析、收藏持久化去重、权限解析与 rwx 开关、chmod/chown/backup 命令校验、
归档格式识别与压缩解压命令构造（含恶意文件名拒绝）、预览类型、exit marker、上传续传决策/剩余字节截取/账本往返与 prune、查找替换。
