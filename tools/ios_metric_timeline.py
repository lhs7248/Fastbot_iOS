"""Self-contained synchronized memory and CPU plot for the iOS report."""
import json
import math

LEFT, RIGHT, BOTTOM = 80, 1030, 372


def metric_timeline(memory, cpu, captures, crashes, interval):
    series = [(memory, 'mib', 'source_index', '内存 · MiB', '#2563eb', 35, 175),
              (cpu, 'value', 'index', 'CPU · 单核 %', '#7c3aed', 220, 360)]
    if not memory and not cpu:
        return '<p>无有效内存或 CPU 采样，未评估。</p>'
    end = max(interval, *(p['t'] for points in (memory, cpu) for p in points))
    x = lambda t: LEFT + (RIGHT - LEFT) * t / end
    svg = [f'<svg id="metric-timeline" viewBox="0 0 1060 410" tabindex="0" '
           f'aria-label="内存和 CPU 共用时间轴，方向键切换采样" role="group">'
           f'<defs><clipPath id="metric-clip"><rect x="{LEFT}" y="16" width="{RIGHT-LEFT}" '
           f'height="{BOTTOM-16}"/></clipPath></defs>']
    curves = []
    for points, key, index, label, color, top, bottom in series:
        svg.append(f'<text x="16" y="{top-12}" fill="{color}">{label}</text>')
        if not points:
            svg.append(f'<text x="{LEFT+15}" y="{(top+bottom)/2}">无有效采样</text>')
            continue
        low = min(p[key] for p in points)
        high = max(p[key] for p in points)
        span = max(high - low, 4 if key == 'mib' else 20)
        step = 10 ** math.floor(math.log10(span / 4))
        step *= next(n for n in (1, 2, 5, 10) if n * step >= span / 4)
        lo = max(0, math.floor((low - step * .2) / step) * step)
        hi = max(lo + 4 * step, math.ceil((high + step * .2) / step) * step)
        y = lambda value: bottom - (bottom - top) * (value - lo) / (hi - lo)
        for tick in range(round((hi - lo) / step) + 1):
            value = lo + tick * step
            line = y(value)
            svg.append(f'<path d="M{LEFT} {line:.2f}H{RIGHT}" stroke="#e2e8f0"/>'
                       f'<text x="{LEFT-9}" y="{line+4:.2f}" text-anchor="end">{value:g}</text>')
        commands = []
        previous = None
        for p in points:
            join = (previous and p[index] == previous[index] + 1
                    and (p['pid'], p['segment']) == (previous['pid'], previous['segment'])
                    and 0 < p['t'] - previous['t'] <= interval * 1.5)
            commands.append(f'{"L" if join else "M"}{x(p["t"]):.8f} {y(p[key]):.3f}')
            previous = p
        curves.append(f'<path d="{" ".join(commands)}" fill="none" stroke="{color}" '
                      'stroke-width="1.5" vector-effect="non-scaling-stroke"/>')
    svg.append(f'<path d="M{LEFT} {BOTTOM}H{RIGHT}" stroke="#64748b"/>')
    svg.append('<g id="metric-ticks">' + ''.join(
        f'<text x="{x(end*i/6):.2f}" y="397" text-anchor="middle">{end*i/6:.1f}s</text>'
        for i in range(7)) + '</g>')
    svg.append('<g clip-path="url(#metric-clip)"><g id="metric-curves">' + ''.join(curves) + '</g>')
    for i, crash in enumerate(crashes):
        stamp = crash['t']
        if stamp is not None and 0 <= stamp <= end:
            svg.append(f'<a href="#crash-{i}" data-metric-time="{stamp}" transform="translate({x(stamp)})">'
                       f'<path d="M0 35V{BOTTOM}" stroke="#dc2626" stroke-dasharray="5 4"/>'
                       f'<text y="30" fill="#b91c1c">E{i+1}</text><title>异常候选 E{i+1} · {stamp:.2f}s</title></a>')
    svg.append(f'<path id="metric-cursor" d="M0 35V{BOTTOM}" stroke="#475569" '
               'stroke-dasharray="3 3" visibility="hidden" pointer-events="none"/></g></svg>')

    samples = {}
    for points, key, column in ((memory, 'mib', 1), (cpu, 'value', 2)):
        for p in points:
            samples.setdefault(p['t'], [p['t'], None, None])[column] = p[key]
    payload = json.dumps(dict(samples=sorted(samples.values()), end=end, interval=interval,
                              captures=sorted([a['t'], a['path']] for a in captures)),
                         separators=(',', ':')).replace('<', '\\u003c')
    return (STYLE + '<section id="metric-chart"><div class="metric-controls">'
            '<button type="button" id="metric-zoom-in">放大时间轴</button> '
            '<button type="button" id="metric-zoom-out">缩小时间轴</button> '
            '<button type="button" id="metric-reset">查看全程</button> '
            '<label>平移时间窗口 <input type="range" id="metric-pan" min="0" max="0" step="0.1" value="0" disabled></label>'
            '</div><div class="metric-plot">' + ''.join(svg) +
            '<div id="metric-tooltip" role="status" hidden><strong id="metric-values"></strong>'
            '<div id="metric-capture-time"></div><img id="metric-capture" alt="前序截图" hidden></div></div></section>'
            f'<script type="application/json" id="metric-timeline-data">{payload}</script>' + INTERACTION)


STYLE = """<style>
.metric-controls{display:flex;gap:8px;flex-wrap:wrap;align-items:center;margin:8px 0}
.metric-controls label{display:flex;align-items:center;gap:8px}
.metric-plot{position:relative}
#metric-timeline{display:block;user-select:none}
#metric-tooltip{pointer-events:none;position:absolute;top:8px;right:8px;max-width:min(295px,47%);
  padding:8px 12px;background:#fff;color:#243047;border:1px solid #cbd5e1;border-radius:8px;box-shadow:0 4px 16px #0f172a26;font-size:14px}
#metric-tooltip.on-left{left:8px;right:auto}
#metric-capture{display:block;max-height:245px;margin:auto}
#metric-capture[hidden]{display:none}
</style>"""

INTERACTION = """<script>
(() => {
  const get = id => document.getElementById(id);
  const {samples, captures, end, interval} = JSON.parse(get('metric-timeline-data').textContent);
  const plot = get('metric-timeline');
  const cursor = get('metric-cursor');
  const tooltip = get('metric-tooltip');
  const image = get('metric-capture');
  const pan = get('metric-pan');
  const left = 80, right = 1030, width = right - left;
  let start = 0, span = end, selected = -1;
  const x = t => left + width * (t - start) / span;
  const clamp = (value, low, high) => Math.max(low, Math.min(high, value));
  const pointer = event => new DOMPoint(event.clientX, event.clientY)
    .matrixTransform(plot.getScreenCTM().inverse());
  function preceding(rows, time) {
    let first = 0, last = rows.length;
    while (first < last) {
      const middle = (first + last) >>> 1;
      if (rows[middle][0] <= time) first = middle + 1;
      else last = middle;
    }
    return first - 1;
  }
  function hide() {
    selected = -1;
    tooltip.hidden = true;
    cursor.setAttribute('visibility', 'hidden');
  }
  function select(index) {
    const [time, memory, cpu] = samples[index];
    selected = index;
    const position = x(time);
    cursor.setAttribute('transform', 'translate(' + position + ')');
    cursor.setAttribute('visibility', 'visible');
    tooltip.classList.toggle('on-left', position > (left + right) / 2);
    tooltip.hidden = false;
    get('metric-values').textContent = time.toFixed(2) + ' 秒 · 内存 '
      + (memory === null ? '无采样' : memory.toFixed(2) + ' MiB')
      + ' · CPU ' + (cpu === null ? '无采样' : cpu.toFixed(2) + '%');
    const capture = captures[preceding(captures, time)];
    get('metric-capture-time').textContent = capture
      ? '截图 ' + capture[0].toFixed(2) + ' 秒 · 早于采样 ' + (time - capture[0]).toFixed(2) + ' 秒'
      : '无可验证的前序截图';
    if (capture) {
      const path = capture[1].split('/').map(encodeURIComponent).join('/');
      if (image.getAttribute('src') !== path) image.setAttribute('src', path);
    }
    image.hidden = !capture;
  }
  function update() {
    hide();
    const scale = end / span;
    get('metric-curves').setAttribute('transform',
      'matrix(' + scale + ' 0 0 1 ' + (x(0) - scale * left) + ' 0)');
    for (const marker of plot.querySelectorAll('[data-metric-time]'))
      marker.setAttribute('transform', 'translate(' + x(Number(marker.dataset.metricTime)) + ')');
    [...get('metric-ticks').children].forEach((tick, i) => {
      const time = start + span * i / 6;
      tick.textContent = time >= 60
        ? Math.floor(time / 60) + 'm ' + (time % 60).toFixed(1) + 's'
        : time.toFixed(1) + 's';
    });
    pan.disabled = span >= end;
    pan.max = end - span;
    pan.value = start;
  }
  function zoom(factor, anchor = .5) {
    const time = start + span * anchor;
    span = clamp(span * factor, Math.min(end, interval * 4), end);
    start = clamp(time - span * anchor, 0, end - span);
    update();
  }
  get('metric-zoom-in').onclick = () => zoom(.5);
  get('metric-zoom-out').onclick = () => zoom(2);
  get('metric-reset').onclick = () => zoom(Infinity);
  pan.oninput = () => {
    start = Number(pan.value);
    update();
  };
  plot.addEventListener('wheel', event => {
    if (!event.ctrlKey && !event.metaKey) return;
    event.preventDefault();
    zoom(event.deltaY < 0 ? .8 : 1.25, clamp((pointer(event).x - left) / width, 0, 1));
  }, {passive:false});
  plot.addEventListener('pointermove', event => {
    const position = pointer(event);
    if (position.x < left || position.x > right || position.y < 16 || position.y > 372) return hide();
    const time = start + span * (position.x - left) / width;
    const before = preceding(samples, time);
    const after = before + 1;
    const index = before < 0 || (after < samples.length && samples[after][0] - time < time - samples[before][0])
      ? after : before;
    const sample = samples[index][0];
    if (sample < start || sample > start + span || Math.abs(sample - time) > interval * .75) return hide();
    if (index !== selected) select(index);
  });
  plot.addEventListener('pointerleave', hide);
  plot.addEventListener('blur', hide);
  plot.addEventListener('keydown', event => {
    if (event.key === 'Escape') return hide();
    if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
    event.preventDefault();
    const first = preceding(samples, start - 1e-7) + 1;
    const last = preceding(samples, start + span);
    if (first > last) return;
    const direction = event.key === 'ArrowLeft' ? -1 : 1;
    select(selected < 0 ? first : clamp(selected + direction, first, last));
  });
  update();
})();
</script>"""
