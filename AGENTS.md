# MemoCard 开发

- 先按 [项目计划](PROJECT_PLAN.md) 和 [实施状态](docs/IMPLEMENTATION_STATUS.md) 确认当前目标。个人笔记内容操作才使用 memocard 技能。
- 改动读写前核对 [Obsidian 兼容约定](docs/OBSIDIAN_COMPATIBILITY.md)。测试使用专用笔记库，保留 Markdown、附件、未知属性与未保存的编辑。不要操作真实个人笔记。
- 按改动范围验证 Web、H5、原生 iOS 或共享核心。Web 界面修复测试通过后，构建并更新[本机服务](docs/LOCAL_WEB.md)，核对实际页面。只改文档无需重启服务。
- 分开报告本地、模拟器、真机和 iCloud 双端验证结果。仅在明确授权范围内提交、推送、发布或安装到真机。
