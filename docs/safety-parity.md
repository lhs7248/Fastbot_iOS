# Android / iOS 安全对齐：第一阶段

范围：只读执行边界、严格配置、同机同用户设备互斥、重复路径保护。Android 原 JNI / SO 与 iOS PortableEngine / ModelReusableAgent 核心保持不变。报告、内存指标和平台补充压力能力尚未统一，不能据此宣称全功能对等。

## 只读

Android 统一入口默认 read_only=true；缺少保护包时拒绝启动，显式非只读历史示例不算只读验收。验收配置必须保持 read_only=true、monkey_profile=navigation、mutation=false，并使用已校验的 guard_jar。已审核业务白名单与实时原始节点复核保留；账户抽屉出现“客服与帮助/设置/退出登录”时不开放其背景目标。固定准备只用一次返回关闭已识别浮层；未知页面停止，不连续盲点。

iOS 统一入口默认 read_only=true；legacy 不支持只读，组合使用直接拒绝。allowed_labels 是最多100个、每个最多100个 UTF-16 单元的精确显示标签，空名单不开放点击。普通输入、密码输入、开关、长按、任意文本、未知标签和危险目标拒绝。允许严格审核的原生语义控件及紧凑 RN 标签；在模型投影和执行前新快照两层校验，实际操作保持原始身份、边界及匹配数量验证。未审核的 Alert/Sheet 停止只读测试；不自动点“允许/OK”，不使用预览根点击或推测边缘返回绕过策略。

两端 blocked_modules 使用精确模块显示标签。排除“经营货盘分析”不等于排除“经营货盘分析（新）”，也不代表异常入口已修复。iOS 含危险后代的容器可能被保守排除，不能将安全策略下未覆盖入口算作通过。

## 严格配置

iOS 拒绝未知键、非法身份字段、非布尔 read_only、布尔值冒充数字、越界时间、危险白名单、控制字符以及非只读时的模块排除。minutes范围1–1440，throttle范围0–60000毫秒，novelty_seconds范围30–3600秒。相同限制在 Runner 原生环境加载时复核，不能通过直接运行 XCTest 绕过。原有 minutes/throttle/sample_interval 等名称保留；不与 Android 参数名强行互换。

Android 继续使用既有严格 JSON 校验；business_idle_seconds（30–3600秒）同时约束无业务切换和无新增已验证业务状态。新保护比 v1.1 更严格，旧长压通过不代表在新门槛下仍通过。

## 设备互斥

两仓库使用一致的 host_device_lock.py，锁位于固定 /tmp 的真实路径下、按用户创建的私有目录，键为平台和设备标识。不同工作目录、不同 TMPDIR 不能绕过。锁文件拒绝符号链接/不安全权限，保持 inode 不删除；由内核 flock 管理。实际自动化子进程继承锁，入口退出但子进程仍活跃时不能释放设备。iOS 处理 SIGTERM 后走既有收尾；Android 保留设备端事务锁、PID身份复核及清理失败留锁。

范围仅限同一电脑、同一用户、采用本协议的入口；不约束外部 AgentDevice、原始 adb/XCTest、人工或另一电脑。设备别名应统一使用同一 UDID/serial。当前没有强占功能，也不会为开始测试而自动终止其他会话。

## 防循环

Android 模型投影协议7继承目录视口身份，根据当前可见且已审核的目录入口区分目录滚动状态，避免不同滚动页共用同一个模型身份；模块点击身份保持稳定。无关文字、屏外入口不制造新身份。真实 Activity、执行前原始节点复核和业务深度计数保持不变。旧协议2/3/4/5/6构件被预检拒绝；投影差异的离线测试通过不等于业务探索真机验收通过。

协议7将执行拒绝/无效果反馈约束到当前语义上下文，滚动耗尽还绑定原始快照；只在模型输入中短期屏蔽对应动作，不代替模型选择业务路径。只读滚动投影为纵向滚动，保留必要的惰性结构，但不假定原模型会过滤零面积候选。原模型部分选择路径仍会提议这些候选，因此适配层每批最多重提议8次，每次重新读取实际页面；拒绝提案不执行或随机扰动、不消耗完整动作节流。没有当前可投影目标时只做有界等待与既有30秒安全返回恢复，不查询无效模型动作。每个业务动作仍由原模型提出并经原始节点重新验证。首页标签条使用跨首页名称变体的短期反馈，业务和详情继续严格隔离。Android DOM 使用新建文档并导入元素，避免不支持的 Document 克隆；空投影禁止随机按键回退。

Android 区分业务切换和新发现。A→B→C 已知页面反复切换不再一直刷新保护时间；只有首次确认的业务页、与原生点击匹配的不同详情记录可刷新新增发现时间。没有配对的详情、标签切换和滚动不作为新发现。保留原有实际时长、目录到达及不同详情门槛。新增报告字段 novelty_discoveries、max_novelty_idle_seconds、novelty_limit_seconds；重复路径原因 business_exploration_repeating。

iOS 对已接受语义上下文设置单调时钟时限，跨探索轮和重启保留。仅使用白名单点击标签/类型和滚动类型；原始几何、路径、动态滚动标签、生成的标识或键盘变化不制造新增进展。到期失败 known_context_timeout。未配置业务档案时，这是控件上下文保护，summary明确 noveltyContextOnly=true、businessCoverageClaimed=false，业务验收为 not_configured。配置 business_profile 后使用审核范围内的可见标题、标志文本及记录标识进行业务验证；只有已授权原生点击与同条详情记录在60秒内配对才算详情，新发现与业务切换均保持固定180秒限制。档案不会扩大 allowed_labels，目录与详情不计入业务列表数量，最终仍未确认的到达不能判通过。策略保守合并相同标签上下文，可能提前停止；不得为跑满而提高门槛或抹去失败轮。

## 启动与证据

Android：使用 tools/stability/run.py --config tools/stability/examples/newbase/fusion-readonly-depth-isolated.json；短测通过后才运行对应 long-isolated 配置。新门槛失败时不继续 Monkey。产物 .stability-runs/<run>/report.json、acceptance.json、exploration-quality.json、recovery.json。实际时长用设备单调时钟区间，主机耗时另列。

iOS：复制 fastbot.readonly.example.json 成本地配置，填写设备/签名/被测 App，并审核 allowed_labels；./run-fastbot --config 本地配置 --dry-run，然后短测。不能只改 bundle_id 就把白名单视为已审核。业务深度模板及边界见 docs/ios-business-depth.md；它是合成模板，尚未完成新基座实机适配。产物 .fastbot/results/<run>/run-summary.json、acceptance.json、exploration/summary.json、report.html。统一格式见 docs/acceptance-contract.md。iOS已接入独立只读原生报告采集并合并稳定性门槛，缺失或不完整证据仍不能通过；仅完成离线验证，支持范围见iOS docs/native-crash-collection.md。业务深度单独判定。

本阶段离线验证与真机验收分别记录。Android/iOS、短测/长压、业务故障/APM接收均单独判断。原始日志、控件树、截图保留本机；没有服务端查询证据时不声称 APM 接收完成。既有交付压缩包保持原样，新交付须在新门槛真机验收之后更新。

原生标签点击进入同Activity、有效原始快照的无可操作上下文时，仅保留一条硬120秒寿命的返回证据，空页面观察不续期。实际返回同一标签条且原目标仍存在后，才从返回时刻重新建立20秒反馈；切换Activity、缺失/无效观察或进入新的业务上下文取消该推断。此生命周期不改变180秒永久停机，不新增业务动作。

协议7仅在真实已接纳标签点击后观察到同Activity未知空页时，保存同标签栏未到期反馈的剩余毫秒；受原120秒证据寿命及失效观察约束，返回同标签栏且原始目标仍有效才恢复一次。剩余量不因重复观察续期，所有保存项计入256总界。语义CLICK同批补充随机事件保留原概率及4个方向键，仅排除立即撤销点击的BACK；模型BACK与既有安全恢复保持。180秒业务/新状态时钟不受这些反馈影响。
