#!/bin/sh
# 机型表：从 target 的设备定义生成，供 README / Release 说明 / 自检共用
#
# 数据来源只有一个：scripts/msm89xx/target/linux/msm89xx/image/msm8916.mk
# 里的 DEVICE_VENDOR / DEVICE_MODEL / DEVICE_DTS 与 $(Device/xxx) 继承关系。
# 不再另存一份 devices.conf —— 那会变成第二个真相源，迟早对不上。
#
# 用法:
#   scripts/device-table.sh                 打印 markdown 表
#   scripts/device-table.sh --json          打印 JSON（工具用）
#   scripts/device-table.sh --get <机型> <字段>   取单个字段（vendor/model/dts/parent）
#   scripts/device-table.sh --check         校验四处是否一致，不一致退出 1
#   scripts/device-table.sh --write-readme  把生成的表写回 README 的标记块
#
# --check 校验的四项:
#   1. msm8916.mk 里定义的机型  ==  config/devices/*.config
#   2. msm8916.mk 里定义的机型  ==  各工作流 inputs.device.options（去掉 all）
#   3. msm8916.mk 里定义的机型  ==  README 标记块里的表
#   4. 每个机型都能解析出 vendor / model / dts（继承链断了会报）
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
exec python3 - "$ROOT" "$@" <<'PY'
import glob
import json
import os
import re
import sys

root = sys.argv[1]
args = sys.argv[2:]

MK = os.path.join(root, 'scripts/msm89xx/target/linux/msm89xx/image/msm8916.mk')
DEVCFG_DIR = os.path.join(root, 'config/devices')
README = os.path.join(root, 'README.md')
WF_DIR = os.path.join(root, '.github/workflows')
BEGIN = '<!-- device-table:begin -->'
END = '<!-- device-table:end -->'

BASE_DEVICE = 'msm8916'


def die(msg):
    print('::error::' + msg if os.environ.get('GITHUB_ACTIONS') else msg, file=sys.stderr)
    sys.exit(1)


# ---------- 解析 msm8916.mk ----------
def parse_mk(path):
    if not os.path.exists(path):
        die('找不到设备定义文件: %s' % path)
    devs, order, cur = {}, [], None
    for raw in open(path, encoding='utf-8'):
        s = raw.strip()
        m = re.match(r'^define\s+Device/(\S+)', s)
        if m:
            cur = m.group(1)
            devs[cur] = {'vendor': '', 'model': '', 'dts': '', 'parent': ''}
            order.append(cur)
            continue
        if s.startswith('endef'):
            cur = None
            continue
        if cur is None or not s:
            continue
        m = re.match(r'^\$\(Device/([^)]+)\)', s)
        if m:
            devs[cur]['parent'] = m.group(1)
            continue
        for key, field in (('DEVICE_VENDOR', 'vendor'),
                           ('DEVICE_MODEL', 'model'),
                           ('DEVICE_DTS', 'dts')):
            m = re.match(r'^%s\s*:=\s*(.+)$' % key, s)
            if m:
                devs[cur][field] = m.group(1).strip()
    return devs, order


def resolve(devs, name, field, seen=None):
    """沿 $(Device/xxx) 继承链往上找字段，找到就返回"""
    seen = seen or set()
    if name in seen or name not in devs:
        return ''
    seen.add(name)
    val = devs[name].get(field) or ''
    if val:
        return val
    parent = devs[name].get('parent') or ''
    return resolve(devs, parent, field, seen) if parent else ''


def build_table(devs, order):
    rows = []
    for full in order:
        if full == BASE_DEVICE:          # 基类，不是真实机型
            continue
        dev = full[len('openstick-'):] if full.startswith('openstick-') else full
        rows.append({
            'id': dev,
            'vendor': resolve(devs, full, 'vendor'),
            'model': resolve(devs, full, 'model'),
            'dts': resolve(devs, full, 'dts'),
            'parent': devs[full].get('parent') or '',
        })

    # 同一份 dts 被多个机型用到时（要么继承、要么各写一遍同一个名字）要说清楚
    by_dts = {}
    for r in rows:
        if r['dts']:
            by_dts.setdefault(r['dts'], []).append(r['id'])
    for r in rows:
        parent = r['parent']
        if parent and parent != BASE_DEVICE:
            r['note'] = '复用 `%s` 的设备树' % parent
            continue
        others = [x for x in by_dts.get(r['dts'], []) if x != r['id']]
        r['note'] = ('与 `%s` 共用同一份 dts' % '`、`'.join(others)) if others else '独立设备树'
    return rows


def render_markdown(rows):
    out = ['| 机型 | 厂商 | 型号 | 设备树 | 说明 |',
           '| --- | --- | --- | --- | --- |']
    for r in rows:
        out.append('| `%s` | %s | %s | `%s` | %s |'
                   % (r['id'], r['vendor'] or '—', r['model'] or '—',
                      r['dts'] or '—', r['note']))
    return '\n'.join(out)


# ---------- 读各处清单 ----------
def device_config_ids():
    if not os.path.isdir(DEVCFG_DIR):
        die('找不到目录 %s' % DEVCFG_DIR)
    return sorted(os.path.basename(p)[:-len('.config')]
                  for p in glob.glob(os.path.join(DEVCFG_DIR, '*.config')))


def workflow_device_options(path):
    """取 inputs.device.options，去掉 all；找不到返回 None"""
    raw = open(path, encoding='utf-8').read()
    lines = raw.replace('\r\n', '\n').split('\n')
    for i, l in enumerate(lines):
        if not re.match(r'^\s+device:\s*$', l):
            continue
        ind = len(l) - len(l.lstrip())
        j = i + 1
        while j < len(lines):
            s = lines[j]
            if not s.strip():
                j += 1
                continue
            cur = len(s) - len(s.lstrip())
            if cur == ind and re.match(r'^\s+\S+:\s*$', s):
                break
            if re.match(r'^\s+options:\s*$', s):
                opts, k = [], j + 1
                oind = len(s) - len(s.lstrip())
                while k < len(lines):
                    m = re.match(r'^(\s+)-\s*(\S+)\s*$', lines[k])
                    if not m or len(m.group(1)) <= oind:
                        break
                    opts.append(m.group(2))
                    k += 1
                return [o for o in opts if o != 'all']
            j += 1
    return None


def readme_block():
    if not os.path.exists(README):
        return None
    txt = open(README, encoding='utf-8').read()
    i, j = txt.find(BEGIN), txt.find(END)
    if i < 0 or j < 0 or j < i:
        return None
    return txt[i + len(BEGIN):j].strip('\n')


# ---------- 命令分发 ----------
devs, order = parse_mk(MK)
rows = build_table(devs, order)
if not rows:
    die('msm8916.mk 里没解析出任何机型')

if args and args[0] == '--json':
    print(json.dumps({r['id']: {k: r[k] for k in ('vendor', 'model', 'dts', 'parent')}
                      for r in rows}, ensure_ascii=False, indent=2))
    sys.exit(0)

if args and args[0] == '--get':
    if len(args) < 3:
        die('用法: device-table.sh --get <机型> <vendor|model|dts|parent>')
    dev, field = args[1], args[2]
    for r in rows:
        if r['id'] == dev:
            print(r.get(field, ''))
            sys.exit(0)
    sys.exit(0)          # 未知机型不报错，交给调用方决定怎么兜底

if args and args[0] == '--write-readme':
    table = render_markdown(rows)
    if not os.path.exists(README):
        die('找不到 README.md')
    # 必须按原文件的换行符写回：README 是 CRLF，用默认文本模式写会整文件变 LF，
    # 在 git 里就是一次「每一行都改了」的假 diff。
    raw = open(README, 'rb').read().decode('utf-8')
    nl = '\r\n' if '\r\n' in raw else '\n'
    i, j = raw.find(BEGIN), raw.find(END)
    if i < 0 or j < 0:
        die('README.md 里找不到标记块 %s / %s' % (BEGIN, END))
    body = table.replace('\n', nl)
    new = raw[:i + len(BEGIN)] + nl + body + nl + raw[j:]
    open(README, 'wb').write(new.encode('utf-8'))
    print('已更新 README.md 的机型表（%d 个机型，换行符 %s）'
          % (len(rows), 'CRLF' if nl == '\r\n' else 'LF'))
    sys.exit(0)

if args and args[0] == '--check':
    problems = []
    mk_ids = [r['id'] for r in rows]
    mk_set = set(mk_ids)

    # 1. 与 config/devices/*.config 比对
    cfg_ids = device_config_ids()
    for d in sorted(mk_set - set(cfg_ids)):
        problems.append('msm8916.mk 有 `%s`，但缺 config/devices/%s.config' % (d, d))
    for d in sorted(set(cfg_ids) - mk_set):
        problems.append('config/devices/%s.config 存在，但 msm8916.mk 里没有这个机型' % d)

    # 2. 与各工作流的 device 下拉比对
    wfs = sorted(glob.glob(os.path.join(WF_DIR, '*.yml')))
    checked_wf = 0
    for wf in wfs:
        opts = workflow_device_options(wf)
        if opts is None:
            continue
        checked_wf += 1
        name = os.path.basename(wf)
        for d in sorted(mk_set - set(opts)):
            problems.append('%s 的 device 下拉缺少 `%s`' % (name, d))
        for d in sorted(set(opts) - mk_set):
            problems.append('%s 的 device 下拉多了 `%s`（msm8916.mk 里没有）' % (name, d))
    if checked_wf == 0:
        problems.append('没有找到任何带 device 下拉的工作流，检查路径 %s' % WF_DIR)

    # 3. 与 README 标记块比对
    blk = readme_block()
    if blk is None:
        problems.append('README.md 缺少标记块 %s / %s' % (BEGIN, END))
    elif blk.strip() != render_markdown(rows).strip():
        problems.append('README.md 的机型表与 msm8916.mk 不一致，跑 '
                        '`scripts/device-table.sh --write-readme` 重新生成')

    # 4. 字段完整性
    for r in rows:
        for f in ('vendor', 'model', 'dts'):
            if not r[f]:
                problems.append('机型 `%s` 解析不出 %s（检查 msm8916.mk 的继承链）' % (r['id'], f))

    if problems:
        print('机型表自检失败，共 %d 项：' % len(problems))
        for p in problems:
            print('  - ' + p)
            if os.environ.get('GITHUB_ACTIONS'):
                print('::error::' + p)
        sys.exit(1)

    print('机型表自检通过：%d 个机型，config/devices、%d 个工作流下拉、README 三处一致'
          % (len(rows), checked_wf))
    sys.exit(0)

if args and args[0] not in ('', '--markdown'):
    die('未知参数: %s（可用: --json / --get / --check / --write-readme）' % args[0])

print(render_markdown(rows))
PY
