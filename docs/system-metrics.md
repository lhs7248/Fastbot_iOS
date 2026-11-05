# 系统数据优先：双端指标与验收清单

更新：2026-11-04。以当前仓库实际采集/解析代码为依据，只完成离线验证，未连接或操作设备。保留原JNI/SO、PortableEngine/Reuse、只读行为和永久180秒门槛。历史设备/APM报告不改写。

## 结论边界

核心证据以系统工具/OS报告、运行时执行和安全/探索记录为准。APM是历史可选客户端旁证，其缺失、失败或接收端未确认不影响任何核心gate，也不是系统指标建设的前置条件。系统证据缺失仍不能通过，APM成功不能补足系统证据。

| 项目 | Android实际实现 | iOS实际实现 | 还缺什么 / 验证状态 |
|---|---|---|---|
| 内存采集 | 包限定meminfo前后核对PID/cmdline/starttime，解析唯一TOTAL PSS数值，保留原文及system-samples.jsonl | DVT sysmon按实际进程名采样physFootprint，规范化为physicalFootprintBytes，保留residentBytes但不代替footprint | 两端已实现数值采样与独立质量，仍需各OS版本真机验证；口径不能等同 |
| 内存语义 | 支持含MEMINFO pid/package头部及唯一TOTAL PSS的明确布局，转为pssBytes，PID/starttime分段；未知布局不通过 | physical footprint字节转MiB展示，按PID/segment分段、基线/峰值/变化率 | PSS是共享页按比例归属等Android口径，physical footprint是Apple口径；不能把绝对数值直接横比，不能以RSS替代 |
| 采样完整性 | deadline采样，内存/CPU独立采集耗时与窗口，预期点/覆盖率/最长gap/时间严格递增/起止覆盖/PID段；至少3个内存点、2个CPU有效区间；尾部有界快照 | readiness首样本、CLI主机序列化时间/到达顺序检查、cadence/缺失/覆盖/最长gap及PID段；至少3个内存点、2个CPU区间；CPU另用设备procAge计时 | 两端均保留独立内存/CPU质量；状态与run/目标/实际采样窗口绑定，未知或缺测不能通过；原生实际时长不因尾采延长 |
| CPU | 只读/proc/stat及目标/proc/PID/stat、cmdline和uptime，同窗口夹取；process ticks差/aggregate前8字段ticks差×100为设备归一化值，再×固定online核数为单核100% | 本地SDK明确cpuTotalUser/cpuTotalSystem/procAge为纳秒；delta(user+system)/delta(procAge)×100，单核100%，不猜raw cpuUsage单位或设备归一值 | 已实现CPU系统采集/CSV或JSON汇总，未真机验证；多核单核口径可>100%。零CPU增量可为真实idle，零时间/回退/缺字段/拓扑变化不当作0 |
| 帧/绘制 | 完成workload后调用dumpsys gfxinfo package保存gfxinfo.txt；实际仅原始文本，未解析帧耗时、jank、分位数或统一门槛 | 未实现帧耗时/卡顿率采集 | Android不是已完成帧指标；两端解析与跨版本定义仍未实现，不是只缺真机 |
| 启动耗时 | 启动/前台smoke属于流程准备/验证，没有受控冷/暖启动场景与指标解析 | devicectl prelaunch及XCTest启动属于准备，没有启动性能指标解析 | 两端未实现标准化启动测量；不能把host等待或业务运行时长当启动耗时 |
| 功耗/能耗 | 未实现目标功耗/电量归因采集 | 未实现能耗指标采集 | 两端未实现；没有以APM客户端日志替代系统功耗 |
| 原生故障 | 包限定Fastbot/Monkey和logcat的crash/ANR/native候选，原始日志和可获得的crash-dump原文；候选未做完整系统故障确认 | 独立只读OS报告baseline/post采集，309、严格归属的298 Jetsam及结构完整旧式文本，未知/歧义不放行 | 两端来源/覆盖不同；iOS延迟/未生成报告及无bundle的未绑定重启Jetsam不能排除；不是所有故障已验证 |
| JS/XCTest | 无与iOS相同的JS/XCTest信号 | 目标日志JS异常与XCTest结果，与native故障失败优先合并 | 平台信号不同，不强行视为同一探针 |
| APM | 可选历史青鸟/Sentry客户端日志，解析/旁证文件写失败单独记录unavailable | 有则保留旁证，核心系统流程没有APM依赖 | 可选，不列核心缺口；server_receipt未验证仍如实显示 |

## 核心门槛与原始数据

共享验收将execution、实际duration、read_only、exploration、cleanup、evidence和stability分开。Android的performance/evidence需要绑定本轮的PSS质量，默认另需CPU质量；两者独立，合法PSS不因CPU读取权限/失败/耗时被直接置无效，但实际出现的采样缺口仍计入质量。evidence/stability还要求本轮系统采集完成无错误、无故障候选；按现有配置请求的gfxinfo等系统文件采集错误仍进入collection_errors。iOS的evidence要求内存质量ok、默认CPU质量ok；unsupported/missing不视为通过。stability仍要求JS/XCTest和绑定本轮OS报告观测均明确通过。性能趋势/阈值提示不自动证明泄漏或健康。

Android系统故障提取必须先执行，APM客户端解析或旁证写入异常不得阻断它，不写入核心collection_errors/cleanup_errors。APM SDK自身的客户端日志失败也不构成工具或业务探索失败；若同轮出现系统crash/ANR，核心故障仍失败。

主要本地证据：Android samples/*-meminfo.txt、samples/*-proc.txt、samples/*-activity.txt、system-samples.jsonl、system-quality.json、timeline.jsonl、gfxinfo.txt、logcat.log、report.json/acceptance.json；iOS performance/samples.jsonl、collector-summary.json、memory.csv、cpu.csv、summary.json、native-crash/、issues.json和run-summary.json/acceptance.json。原始文件可含敏感信息，保留本机。

## 配置升级与边界

cpu_required默认true：旧配置不必增加键即可尝试CPU，但新验收不再接受只有一条TOTAL或没有CPU证据的旧成功条件。新测量需独立通过内存及CPU质量；缺失或未知默认非通过，未设置CPU使用率健康/性能阈值。旧报告不改写，历史短测与旧acceptance运行结果不能作为新契约通过证据直接复用。

明确只验内存时设置cpu_required=false；Android跳过CPU/proc-stat采集，iOS同一sysmon流若有CPU仍可展示但不要求其通过。两端均标explicit memory_only，full_metrics_passed/fullMetricsPassed保持false，不宣称全指标验收通过。

配置片段（合入现有已审核配置，不是完整配置）：

```json
{"cpu_required": true}
```

iOS命令行等价开关为--cpu-required/--no-cpu-required；Android使用JSON布尔值。字符串false、数字0或null均不能代替布尔值。内存口径PSS和physicalFootprint不可直接横比。

本地SDK研究说明：pymobiledevice3 CLI生成timestamp使用主机datetime.now，不能作为CPU分母。iOSCPU只用设备procAge差，并校验其与本轮采样窗口一致；缓冲突发不按主机1ms伪造CPU峰值。所有进程PID/start变化先重新建立CPU基线，不跨重启求差；未知计数器unsupported、未提供证据missing、已提供但不完整/回退unavailable或incomplete，均不默认通过。AndroidCPU拓扑变化、聚合ticks不增、源uptime不增或进程ticks回退拒绝该区间；不假定CLK_TCK。

## 仍未实现与待验证

- Android标准数值PSS与CPU质量、iOSCPU采集代码已完成离线实现。实际/proc访问权限、sysmon字段、不同系统版本与真实页面短测/长压仍待另外授权的设备验证。
- Androidgfxinfo仍只是原文；两端帧统计/卡顿指标、标准化冷暖启动耗时及功耗/能耗归因仍未实现，不是只待真机。
- 系统采样失败仍必须完成既有transaction.cleanup；质量文件写失败保留真实错误。可选APM不参与此链路，原模型、只读边界和永久180秒门槛未变。
