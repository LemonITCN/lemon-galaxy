#!/usr/bin/env python3
"""LemonGalaxy 应用图标：一份画法，生成各端所有图标文件。

画法与 Mac 主控端的 AppMark（lemon-galaxy-control-macos/Sources/LemonGalaxy/UI/Login/LoginView.swift）一致，
以方块边长 T 为单位：
  - 方块：苹果连续圆角（圆角 0.24T），自上而下 #1B1F2A → #0E1016
  - 三段弧线：圆心在方块中心，外圈半径 0.3T（200°–340°、20°–160°），内圈半径 0.18T（290°–70°），
    线宽 0.055T、圆头，左上 → 右下 #F5D90A → #7BD35A 渐变（渐变范围是方块内缩 0.2T 的那一块）
  - 中心圆点：半径 0.065T，#F5D90A
角度按屏幕坐标（y 向下），从 0° 往 90° 是顺时针。

各端只是留边不同：macOS 四周留 10% 透明（系统图标网格）；Windows、Linux 留 1/64；iOS 铺满整块不透明（系统自己切圆角）；
安卓自适应图标把方块放在 108dp 画布正中的 72dp 可见区，底色与图案分两层。

用法（macOS 上，要 rsvg-convert、iconutil 与 Pillow）：
    python3 scripts/icons/make_icons.py
改了画法就重新跑一遍，把生成的文件一起提交。各端界面里自绘的标志（AppMark）按同一组数字画，改这里要同步改那几处。
"""
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile

from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))

BG_TOP, BG_BOTTOM = '#1B1F2A', '#0E1016'
STROKE_FROM, STROKE_TO = '#F5D90A', '#7BD35A'
DOT = '#F5D90A'
ARCS = [(0.3, 200, 340), (0.3, 20, 160), (0.18, 290, 70)]
STROKE_W = 0.055
DOT_R = 0.065
CORNER = 0.24


def num(v):
    s = ('%.3f' % v).rstrip('0').rstrip('.')
    return '0' if s == '-0' else s


def squircle(x, y, w, h, r):
    """苹果连续圆角矩形的贝塞尔近似（PaintCode 公布的系数），与 SwiftUI RoundedRectangle 默认样式一致"""
    r = min(r, min(w, h) / 2 / 1.52866483)
    right, bottom = x + w, y + h
    out = []

    def pt(p):
        return '%s %s' % (num(p[0]), num(p[1]))

    def corner(P):
        out.append('C%s %s %s' % (pt(P(1.08849323, 0)), pt(P(0.86840689, 0)), pt(P(0.66993427, 0.06549600))))
        out.append('L%s' % pt(P(0.63149399, 0.07491100)))
        out.append('C%s %s %s' % (pt(P(0.37282392, 0.16905899)), pt(P(0.16906013, 0.37282401)), pt(P(0.07491176, 0.63149399))))
        out.append('L%s' % pt(P(0.06549600, 0.66993427)))
        out.append('C%s %s %s' % (pt(P(0, 0.86840701)), pt(P(0, 1.08849299)), pt(P(0, 1.52866483))))

    # 每个角：a 沿当前边量，b 沿下一条边量
    tr = lambda a, b: (right - a * r, y + b * r)
    br = lambda a, b: (right - b * r, bottom - a * r)
    bl = lambda a, b: (x + a * r, bottom - b * r)
    tl = lambda a, b: (x + b * r, y + a * r)
    out.append('M%s' % pt((x + 1.52866483 * r, y)))
    out.append('L%s' % pt(tr(1.52866483, 0)))
    corner(tr)
    out.append('L%s' % pt(br(1.52866483, 0)))
    corner(br)
    out.append('L%s' % pt(bl(1.52866483, 0)))
    corner(bl)
    out.append('L%s' % pt(tl(1.52866483, 0)))
    corner(tl)
    out.append('Z')
    return ' '.join(out)


def arcs_path(cx, cy, t):
    parts = []
    for k, a, b in ARCS:
        rad = k * t
        p = (cx + rad * math.cos(math.radians(a)), cy + rad * math.sin(math.radians(a)))
        q = (cx + rad * math.cos(math.radians(b)), cy + rad * math.sin(math.radians(b)))
        parts.append('M%s %s A%s %s 0 0 1 %s %s' % (num(p[0]), num(p[1]), num(rad), num(rad), num(q[0]), num(q[1])))
    return ' '.join(parts)


def svg(canvas, tile, full_bleed=False):
    """canvas：画布边长；tile：方块边长（居中）；full_bleed：底色铺满整块、不切圆角（iOS）"""
    o = (canvas - tile) / 2
    c = canvas / 2
    if full_bleed:
        bg = '<rect width="%s" height="%s" fill="url(#bg)"/>' % (num(canvas), num(canvas))
    else:
        bg = '<path d="%s" fill="url(#bg)"/>' % squircle(o, o, tile, tile, CORNER * tile)
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="{cv}" height="{cv}" viewBox="0 0 {cv} {cv}">\n'
        '  <defs>\n'
        '    <linearGradient id="bg" x1="0" y1="{y0}" x2="0" y2="{y1}" gradientUnits="userSpaceOnUse">'
        '<stop offset="0" stop-color="{bt}"/><stop offset="1" stop-color="{bb}"/></linearGradient>\n'
        '    <linearGradient id="st" x1="{s0}" y1="{s0}" x2="{s1}" y2="{s1}" gradientUnits="userSpaceOnUse">'
        '<stop offset="0" stop-color="{sf}"/><stop offset="1" stop-color="{stt}"/></linearGradient>\n'
        '  </defs>\n'
        '  {bg}\n'
        '  <path d="{arcs}" fill="none" stroke="url(#st)" stroke-width="{sw}" stroke-linecap="round"/>\n'
        '  <circle cx="{c}" cy="{c}" r="{dr}" fill="{dot}"/>\n'
        '</svg>\n'
    ).format(
        cv=num(canvas), y0=num(0 if full_bleed else o), y1=num(canvas if full_bleed else o + tile),
        bt=BG_TOP, bb=BG_BOTTOM, s0=num(o + 0.2 * tile), s1=num(o + 0.8 * tile), sf=STROKE_FROM, stt=STROKE_TO,
        bg=bg, arcs=arcs_path(c, c, tile), sw=num(STROKE_W * tile), c=num(c), dr=num(DOT_R * tile), dot=DOT,
    )


def render(svg_text, px, tmp):
    src = os.path.join(tmp, 'in.svg')
    out = os.path.join(tmp, 'out.png')
    with open(src, 'w') as f:
        f.write(svg_text)
    subprocess.run(['rsvg-convert', '-w', str(px), '-h', str(px), src, '-o', out], check=True)
    return Image.open(out).convert('RGBA')


def png_bytes(img, tmp):
    p = os.path.join(tmp, 'save.png')
    img.save(p, optimize=True)  # 8 位 RGBA、不隔行（Windows 原生被控端编译时自己解这些 PNG，只认这种）
    with open(p, 'rb') as f:
        return f.read()


def margin_tile(px, margin):
    """留边后的方块边长；小图按整像素留边，边缘不发虚"""
    m = round(px * margin)
    return px - 2 * m


def write(path, data, mode='wb'):
    full = os.path.join(ROOT, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, mode) as f:
        f.write(data)
    print('  ', path)


def make_icns(path, tmp):
    iconset = os.path.join(tmp, 'AppIcon.iconset')
    shutil.rmtree(iconset, ignore_errors=True)
    os.makedirs(iconset)
    for base in (16, 32, 128, 256, 512):
        for mul in (1, 2):
            px = base * mul
            img = render(svg(px, px * 0.8), px, tmp)
            img.save(os.path.join(iconset, 'icon_%dx%d%s.png' % (base, base, '@2x' if mul == 2 else '')))
    out = os.path.join(tmp, 'AppIcon.icns')
    subprocess.run(['iconutil', '-c', 'icns', iconset, '-o', out], check=True)
    with open(out, 'rb') as f:
        write(path, f.read())


def make_ico(path, tmp):
    sizes = (16, 20, 24, 32, 40, 48, 64, 128, 256)
    blobs = [png_bytes(render(svg(px, margin_tile(px, 1 / 64)), px, tmp), tmp) for px in sizes]
    head = struct.pack('<HHH', 0, 1, len(sizes))
    off = 6 + 16 * len(sizes)
    entries = b''
    for px, b in zip(sizes, blobs):
        wh = 0 if px >= 256 else px
        entries += struct.pack('<BBBBHHII', wh, wh, 0, 0, 1, 32, len(b), off)
        off += len(b)
    write(path, head + entries + b''.join(blobs))


def android_vectors():
    # 108dp 画布，方块是中间 72dp（18–90）
    t, o = 72.0, 18.0
    arcs = arcs_path(54, 54, t)
    sw = num(STROKE_W * t)
    dot = 'M%s 54 a%s %s 0 1 1 %s 0 a%s %s 0 1 1 %s 0 Z' % (
        num(54 - DOT_R * t), num(DOT_R * t), num(DOT_R * t), num(2 * DOT_R * t), num(DOT_R * t), num(DOT_R * t), num(-2 * DOT_R * t))
    head = ('<?xml version="1.0" encoding="utf-8"?>\n'
            '<!-- 由 scripts/icons/make_icons.py 生成，别手改 -->\n')
    vec = ('<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
           '    xmlns:aapt="http://schemas.android.com/aapt"\n'
           '    android:width="108dp"\n    android:height="108dp"\n'
           '    android:viewportWidth="108"\n    android:viewportHeight="108">\n')
    background = head + vec + (
        '    <path android:pathData="M0,0h108v108h-108z">\n'
        '        <aapt:attr name="android:fillColor">\n'
        '            <gradient android:type="linear" android:startX="54" android:startY="{o}" android:endX="54" android:endY="{e}">\n'
        '                <item android:offset="0" android:color="#FF{bt}" />\n'
        '                <item android:offset="1" android:color="#FF{bb}" />\n'
        '            </gradient>\n'
        '        </aapt:attr>\n'
        '    </path>\n'
        '</vector>\n').format(o=num(o), e=num(o + t), bt=BG_TOP[1:], bb=BG_BOTTOM[1:])
    foreground = head + vec + (
        '    <path\n'
        '        android:pathData="{arcs}"\n'
        '        android:strokeWidth="{sw}"\n'
        '        android:strokeLineCap="round"\n'
        '        android:fillColor="#00000000">\n'
        '        <aapt:attr name="android:strokeColor">\n'
        '            <gradient android:type="linear" android:startX="{s0}" android:startY="{s0}" android:endX="{s1}" android:endY="{s1}">\n'
        '                <item android:offset="0" android:color="#FF{sf}" />\n'
        '                <item android:offset="1" android:color="#FF{st}" />\n'
        '            </gradient>\n'
        '        </aapt:attr>\n'
        '    </path>\n'
        '    <path android:pathData="{dot}" android:fillColor="#FF{d}" />\n'
        '</vector>\n').format(arcs=arcs, sw=sw, s0=num(o + 0.2 * t), s1=num(o + 0.8 * t),
                              sf=STROKE_FROM[1:], st=STROKE_TO[1:], dot=dot, d=DOT[1:])
    monochrome = head + vec.replace('    xmlns:aapt="http://schemas.android.com/aapt"\n', '') + (
        '    <path android:pathData="{arcs}" android:strokeWidth="{sw}" android:strokeLineCap="round" '
        'android:strokeColor="#FF000000" android:fillColor="#00000000" />\n'
        '    <path android:pathData="{dot}" android:fillColor="#FF000000" />\n'
        '</vector>\n').format(arcs=arcs, sw=sw, dot=dot)
    res = 'lemon-galaxy-mobile-android/app/src/main/res/drawable/'
    write(res + 'ic_launcher_background.xml', background, 'w')
    write(res + 'ic_launcher_foreground.xml', foreground, 'w')
    write(res + 'ic_launcher_monochrome.xml', monochrome, 'w')


def main():
    for tool in ('rsvg-convert', 'iconutil'):
        if not shutil.which(tool):
            sys.exit('缺少 %s' % tool)
    with tempfile.TemporaryDirectory() as tmp:
        print('标准图（方块铺满画布）')
        write('scripts/icons/app-icon.svg', svg(1024, 1024), 'w')
        print('服务器网页')
        write('lemon-galaxy-server/web/public/favicon.svg', svg(1024, 1024), 'w')
        print('macOS')
        make_icns('lemon-galaxy-control-macos/Packaging/AppIcon.icns', tmp)
        make_icns('lemon-galaxy-worker-macos/Packaging/AppIcon.icns', tmp)
        print('Windows')
        make_ico('lemon-galaxy-control-windows/LemonGalaxy/Resources/LemonGalaxy.ico', tmp)
        make_ico('lemon-galaxy-worker-windows/gui/Resources/LemonGalaxyWorker.ico', tmp)
        print('Linux')
        base = 'lemon-galaxy-worker-linux/packaging/icons/'
        for px in (16, 22, 24, 32, 48, 64, 96, 128, 256, 512):
            img = render(svg(px, margin_tile(px, 1 / 64)), px, tmp)
            write(base + 'hicolor/%dx%d/apps/lemon-galaxy-worker.png' % (px, px), png_bytes(img, tmp))
        write(base + 'lemon-galaxy-worker.png', png_bytes(render(svg(1024, margin_tile(1024, 1 / 64)), 1024, tmp), tmp))
        print('iOS')
        img = render(svg(1024, 1024, full_bleed=True), 1024, tmp).convert('RGB')  # App Store 要不透明
        p = os.path.join(tmp, 'ios.png')
        img.save(p, optimize=True)
        with open(p, 'rb') as f:
            write('lemon-galaxy-mobile-ios/App/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png', f.read())
        print('安卓')
        android_vectors()


if __name__ == '__main__':
    main()
