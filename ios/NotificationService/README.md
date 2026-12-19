# iOS 通知扩展发布

扩展使用 `im.navo.app.NotificationService`，只处理系统交给它的可修改通知。原始推送数据保留给主应用校验。共享容器存储展示偏好和短期提醒记录，不保存回复正文。缺少预览偏好时，可识别的消息只显示通用提示。

## 首次配置

1. 在 Apple Developer 为主应用 `im.navo.app` 和扩展同时启用 `group.im.navo.app.notifications`。
2. 使用同一团队分别生成 App Store 分发描述文件。在 GitHub Actions 的 `release-ios` 环境更新主应用的 `IOS_PROVISIONING_PROFILE_B64`，将扩展描述文件的 Base64 值放入 `IOS_NOTIFICATION_PROFILE_B64`。勿将描述文件提交到仓库。
3. 发布工作流会检查两个描述文件的 App Group 并在构建时加入扩展。缺少扩展变量时沿用普通 IPA 打包流程。配置不匹配时签名脚本会终止构建。
4. 解包 IPA，确认 `Payload/Runner.app/PlugIns/NotificationService.appex` 存在，两个签名都包含共享组，版本一致。安装后打开主应用一次同步偏好。
5. 使用含 `mutable-content: 1` 和可见 alert 的真实 APNs 消息验证预览、锁定、分组、快捷回复和已读。单独测试不经过扩展的系统直显消息，检查唤醒后不会再次响铃。

扩展无法控制未交给它的系统通知。请参阅 [Apple 远程通知说明](https://developer.apple.com/documentation/UserNotifications/generating-a-remote-notification)。
