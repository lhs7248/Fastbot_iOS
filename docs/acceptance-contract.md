# 双端统一验收格式（schema_version 1）

两端保留各自原模型，统一证据含义与报告状态，不强行使用相同事件接口。Android 使用原 Fastbot JNI/SO 加只读适配层，随后串行运行系统 Monkey；iOS 使用原 PortableEngine/Reuse 加 XCTest 只读执行层。iOS 没有 Android 系统 Monkey，报告明确标为 not_supported。

## 输出与状态

每轮 `acceptance.json` 嵌入 Android 的 `report.json` 或 iOS 的 `run-summary.json`。`tool_acceptance` 列出 passed、failed_gates、incomplete_gates；必需门槛只有全部明确通过才能通过。状态为 passed、failed、not_evaluated（证据不足）、not_configured（未配置）、not_supported（平台不支持）。缺失不能当成通过。

| 门槛 | 证据含义 |
|---|---|
| execution | 本轮原生执行完成且主机退出结果成功 |
| duration | 原生运行时钟达到配置时长；不以主机启动或收尾耗时补足 |
| read_only | 配置与运行时保护一致，排除入口已验证且没有执行记录 |
| exploration | 业务页与不同详情记录达标，真实原生目录点击后到达目录，持续进展门槛满足 |
| cleanup | 仅报告本平台实际核对的清理范围 |
| evidence | 原生证据和配置要求的采集完整 |
| stability | 保留各平台监测信号及其范围，不把未采集的故障类型当成已验证 |

Android 的运行时长取唯一且合法的 PROGRESS_START/END 设备单调时钟区间；中断缺少结束标记时标为未取得完整时长，主机耗时另存。iOS 使用原生 CACurrentMediaTime 区间。配置时长和深度要求由本轮配置提供，不能只相信报告里的 passed 布尔值。

业务页数量不含首页目录和详情；详情必须匹配已成功执行的原生点击与同一条记录，重复到达不增加不同记录数。页面文字、滚动位置和标签变化不产生虚构的新业务进展。此次新基座配置保持至少 3 个业务页、2 条不同详情、原生目录到达和 180 秒门槛。

iOS 需要显式审阅 business_profile 的页面范围、标题、标志文本和记录格式；该配置只观察，不扩大 allowed_labels。未配置时继续使用一般上下文探索，业务深度验收显示 not_configured。当前业务配置示例是合成模板，不能直接当成新基座实机适配已完成。

## 分离的结论

- supplemental_stress：Android 必须完成本轮串行 Monkey；iOS 明确不支持，不能据此声称完整融合能力相同。
- fixed_business_checks：只代表配置脚本自己的断言范围。business_correctness 始终不由随机探索自动判为正确。
- performance：系统采样质量与性能基准结论分开。Android核对绑定本轮/目标/实际窗口的数值PSS与CPU独立质量：预期点/覆盖/gap、时间严格递增、起止与PID/start分段；iOS核对physicalFootprint及设备纳秒CPU独立质量。两端cpu_required默认true，缺失CPU不能通过；显式false只验内存且full_metrics_passed=false，不等于全指标通过。两者passed不是等价的性能健康证明，PSS与physicalFootprint数值不可直接比较。
- apm：历史可选旁证，完全不参与核心execution/duration/read_only/exploration/cleanup/evidence/stability或tool_acceptance判定。缺失、客户端失败、解析失败、旁证文件写入失败、接收端未查询均不改变核心gate，也不能掩盖系统故障。Android先保留系统故障候选，再单独尝试客户端旁证；可选异常记为apm.collection_status=unavailable，不提升为系统采集/清理失败。server_receipt没有后台证据时仍为not_verified，但接收端确认不是本轮核心缺口。
- iOS 清理只核对本轮主机子进程，不能等同于 Android 设备配置恢复。iOS stability 合并 JavaScript/XCTest 与独立OS报告采集，失败优先。原生采集须完成测试前基线及相隔10秒的两次收尾快照，证据绑定本轮、目标和时间窗口；缺失或不完整为 not_evaluated，确认目标故障为 failed。仅在两类观测明确通过时才可通过该门槛。支持现代两段JSON的309、Jetsam298及完整旧式文本crash。Jetsam须逐process明确reason且PID/可执行名绑定本轮bundle启动结果；largestProcess或仅在进程表出现不代表被kill，仅按进程名采样的重启PID不证明bundle归属。旧式文本须核对Identifier/Process/Path、带时区时间、报告版本和最终Binary Images段。未知变体、身份或时间模糊记录使证据不完整。无报告仅代表观察窗口内未见支持格式的目标故障，不能排除延迟落盘、未生成报告的终止或OOM；当前只完成离线验证。缺少原生证据时返回非零，不能用JavaScript未报错替代。

相同 acceptance.py 随两端交付，平台证据先归一化再判定。原始平台日志、截图和失败轮保留，不能合并不同轮覆盖或改写历史结果来取得通过。

Android 另输出 `exploration-watchdog.json`：保存主机单调时钟的停机门槛、最长间隔及首次失效原因/时间；到达或超过 180 秒即永久失效，迟到页面不能恢复。它与设备日志重建的 `exploration-quality.json` 分开保留，不互相覆盖。


系统指标的已实现采集、原始文件、解析/质量及未实现项见 [系统指标清单](system-metrics.md)。Android有收尾gfxinfo原文但未实现帧统计解析；CPU已离线实现（Androidproc ticks设备归一×核数，iOS纳秒counter/procAge；单核100%可超过100%）；帧指标解析、标准化启动耗时和功耗在两端仍未实现，不应写成仅待真机验证。历史APM结果保留原样，本次只调整今后可选旁证异常处理。

新增系统质量不以CPU占用高低作健康门槛，也不放宽业务180秒阈值。CPU身份变化建立新基线，source计数回退/零时间/缺测不能当零占用。Android指标写盘/收尾失败仍执行恢复；独立内存窗口不因CPU可选耗时误置无效。新契约要求重新取得本轮采样证据，不能复用旧短测的通过。
