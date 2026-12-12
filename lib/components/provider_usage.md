# 状态管理规范：setState vs ChangeNotifier + Provider

## 判定规则

**用 setState（组件局部瞬态）**：
- 只影响当前 Widget 及其直接子树的一次性 UI 状态：表单字段、加载/忙碌标志、
  面板开合、动画值、滚动偏移、拖拽/悬停、`_openReposition` 等定位中间态。
- 变更频率高、仅本组件关心、无需跨屏存活的状态。

**用 ChangeNotifier + Provider / ListenableBuilder（共享状态）**：
- 被 ≥2 个不共享子树的组件读取（如聊天多选状态被 header、动作条、行勾选共同
  使用 → `ChatSelectionController`）；
- 需要跨页面/跨屏存活或在离开后保留（如 `ChatViewModel`、`ThemeController`、
  `GlassMotion`、`DownloadManagerController`）；
- 变更只应通知“依赖它的窄范围”，避免整页重建。

## 反模式
- 不要为了“消灭 setState”把局部瞬态状态全局化：`notifyListeners()` 的听众通常
  比局部 State 更宽，重建范围变大、性能反而更差。
- 不要在 `build` 里调用会触发 `notifyListeners` 的方法；用 `addPostFrameCallback`
  或事件回调延迟到帧后。
- 宽 `ListenableBuilder(listenable: _vm/_model)` 只包“确实随该模型变化”的子树；
  高频 notify（typing/online）与低频 UI（标题/列表）分开监听。

## 现有共享控制器参考
- `ChatViewModel` / `ChatListViewModel`：聊天与列表数据（指纹变更检测 + 防抖）。
- `ChatSelectionController`：聊天多选/文本选择（行勾选窄监听）。
- `ThemeController`：主题/玻璃强度（`FrostedSurface` 用 `Selector` 只取所需值）。
- `GlassMotion`：滚动/过渡期间玻璃模糊降级（全局 but 只被玻璃件监听）。
- `KeywordBlocker` / `DownloadManagerController` /
  `MomentsViewModel` 等同理。
