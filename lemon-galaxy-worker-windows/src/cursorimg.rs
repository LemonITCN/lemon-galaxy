//! 光标形状（docs/protocol.md 8.3.1）：把 GetIconInfo 取出的光标位图转成不预乘的 RGBA，边长超过 256 的等比缩小。
//! 纯数据，不依赖 Windows 接口（本机也能跑单元测试）；取位图在 win/cursor.rs。

use galaxy_proto::peer::CursorImage;

/// 位图边长上限：超过的当作取错了（正常光标最大几百像素）
pub const MAX_SOURCE: u32 = 2048;

/// 光标位图：都已用 GetDIBits 取成 32 位、自顶向下，每像素 B G R X 四字节。
pub struct Bitmaps<'a> {
    pub width: u32,
    /// 光标高度（单色光标的掩码位图是它的两倍高）
    pub height: u32,
    pub hot_x: u32,
    pub hot_y: u32,
    /// hbmColor；单色光标没有
    pub color: Option<&'a [u8]>,
    /// hbmMask（单色位图取成 32 位后 0 为黑、1 为白）。彩色光标至少与光标一样高，单色光标两倍高：上半 AND、下半 XOR
    pub mask: &'a [u8],
}

/// 转成 `CursorImage`。屏幕上的效果是「(底色 AND 掩码) XOR 颜色」：
/// - 带 alpha 的 32 位彩色光标照搬（GetDIBits 给的就是不预乘的），掩码不用；
/// - 其余按掩码：AND=0 画颜色（单色光标 XOR=1 白、0 黑）；AND=1 且颜色为黑是透明；
///   AND=1 且颜色不为黑是反色（I 形光标就是这种）。远端没法反色，画成黑色，四周透明的地方加一圈白边，亮暗背景上都看得见。
pub fn convert(b: &Bitmaps) -> Option<CursorImage> {
    let (w, h) = (b.width as usize, b.height as usize);
    if w == 0 || h == 0 || b.width > MAX_SOURCE || b.height > MAX_SOURCE {
        return None;
    }
    let n = w * h;
    let mask_rows = if b.color.is_some() { h } else { 2 * h };
    if b.mask.len() < w * mask_rows * 4 || b.color.map(|c| c.len() < n * 4).unwrap_or(false) {
        return None;
    }
    // 掩码位：比中灰亮的算 1
    let bit = |i: usize| {
        let p = &b.mask[i * 4..i * 4 + 3];
        p[0] as u32 + p[1] as u32 + p[2] as u32 >= 384
    };
    let mut rgba = vec![0u8; n * 4];
    let mut invert = vec![false; n];
    let mut any_invert = false;
    match b.color {
        Some(c) if c[..n * 4].chunks_exact(4).any(|p| p[3] != 0) => {
            for (d, s) in rgba.chunks_exact_mut(4).zip(c.chunks_exact(4)) {
                d.copy_from_slice(&[s[2], s[1], s[0], s[3]]);
            }
        }
        color => {
            for i in 0..n {
                let xor = match color {
                    Some(c) => [c[i * 4 + 2], c[i * 4 + 1], c[i * 4]],
                    None if bit(n + i) => [255; 3],
                    None => [0; 3],
                };
                let px = if !bit(i) {
                    [xor[0], xor[1], xor[2], 255]
                } else if xor == [0; 3] {
                    [0; 4]
                } else {
                    invert[i] = true;
                    any_invert = true;
                    [0, 0, 0, 255]
                };
                rgba[i * 4..i * 4 + 4].copy_from_slice(&px);
            }
        }
    }
    if any_invert {
        outline(&mut rgba, &invert, w, h);
    }
    let hot = ((b.hot_x as usize).min(w - 1), (b.hot_y as usize).min(h - 1));
    let (rgba, w, h, hot) = shrink(rgba, w, h, hot, CursorImage::MAX_SIDE as usize);
    let img = CursorImage { width: w as u16, height: h as u16, hot_x: hot.0 as u16, hot_y: hot.1 as u16, rgba };
    img.valid().then_some(img)
}

/// 反色像素周围（八邻域）透明的地方画成白色
fn outline(rgba: &mut [u8], invert: &[bool], w: usize, h: usize) {
    for y in 0..h {
        for x in 0..w {
            let i = y * w + x;
            if rgba[i * 4 + 3] != 0 {
                continue;
            }
            let near = (y.saturating_sub(1)..(y + 2).min(h)).any(|ny| (x.saturating_sub(1)..(x + 2).min(w)).any(|nx| invert[ny * w + nx]));
            if near {
                rgba[i * 4..i * 4 + 4].copy_from_slice(&[255; 4]);
            }
        }
    }
}

/// 长边超过 `max` 时等比缩小（按面积平均，颜色按 alpha 加权，透明处不带黑边），热点跟着缩
fn shrink(rgba: Vec<u8>, w: usize, h: usize, hot: (usize, usize), max: usize) -> (Vec<u8>, usize, usize, (usize, usize)) {
    if w <= max && h <= max {
        return (rgba, w, h, hot);
    }
    let big = w.max(h);
    let dw = ((w * max + big / 2) / big).clamp(1, max);
    let dh = ((h * max + big / 2) / big).clamp(1, max);
    let mut out = vec![0u8; dw * dh * 4];
    for dy in 0..dh {
        let (y0, y1) = (dy * h / dh, ((dy + 1) * h).div_ceil(dh));
        for dx in 0..dw {
            let (x0, x1) = (dx * w / dw, ((dx + 1) * w).div_ceil(dw));
            let (mut sum, mut alpha, mut count) = ([0u64; 3], 0u64, 0u64);
            for sy in y0..y1 {
                for sx in x0..x1 {
                    let p = &rgba[(sy * w + sx) * 4..][..4];
                    let a = p[3] as u64;
                    for k in 0..3 {
                        sum[k] += p[k] as u64 * a;
                    }
                    alpha += a;
                    count += 1;
                }
            }
            if alpha > 0 {
                let o = &mut out[(dy * dw + dx) * 4..][..4];
                for k in 0..3 {
                    o[k] = ((sum[k] + alpha / 2) / alpha) as u8;
                }
                o[3] = ((alpha + count / 2) / count) as u8;
            }
        }
    }
    let hot = ((hot.0 * dw / w).min(dw - 1), (hot.1 * dh / h).min(dh - 1));
    (out, dw, dh, hot)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 单色位图取成 32 位后的一个像素
    fn m(on: bool) -> [u8; 4] {
        if on {
            [255, 255, 255, 0]
        } else {
            [0, 0, 0, 0]
        }
    }

    fn px(img: &CursorImage, x: usize, y: usize) -> [u8; 4] {
        let i = (y * img.width as usize + x) * 4;
        img.rgba[i..i + 4].try_into().unwrap()
    }

    const CLEAR: [u8; 4] = [0, 0, 0, 0];
    const BLACK: [u8; 4] = [0, 0, 0, 255];
    const WHITE: [u8; 4] = [255, 255, 255, 255];

    #[test]
    fn mono_four_cases() {
        // 2x2 单色光标：(AND, XOR) = (1,0) 透明、(0,0) 黑、(0,1) 白、(1,1) 反色
        let and = [true, false, false, true];
        let xor = [false, false, true, true];
        let mask: Vec<u8> = and.iter().chain(xor.iter()).flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: 2, height: 2, hot_x: 1, hot_y: 0, color: None, mask: &mask }).unwrap();
        assert_eq!((img.width, img.height, img.hot_x, img.hot_y), (2, 2, 1, 0));
        // 左上本来透明，挨着右下的反色像素，变成白边
        assert_eq!(px(&img, 0, 0), WHITE);
        assert_eq!(px(&img, 1, 0), BLACK);
        assert_eq!(px(&img, 0, 1), WHITE);
        assert_eq!(px(&img, 1, 1), BLACK);
    }

    #[test]
    fn mono_invert_outline() {
        // 5x5：中间一列 3 个反色像素（I 形光标的样子），其余透明；紧挨着放一个普通黑点 (1, 2)
        let (w, h) = (5usize, 5usize);
        let mut and = vec![true; w * h];
        let mut xor = vec![false; w * h];
        for y in 1..4 {
            xor[y * w + 2] = true;
        }
        and[2 * w + 1] = false;
        let mask: Vec<u8> = and.iter().chain(xor.iter()).flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: 5, height: 5, hot_x: 2, hot_y: 2, color: None, mask: &mask }).unwrap();
        for y in 1..4 {
            assert_eq!(px(&img, 2, y), BLACK, "反色画成黑");
        }
        // 八邻域白边：上下两端与左右两侧
        for (x, y) in [(1, 0), (2, 0), (3, 0), (1, 1), (3, 1), (1, 3), (3, 3), (1, 4), (2, 4), (3, 4)] {
            assert_eq!(px(&img, x, y), WHITE, "({x}, {y}) 应是白边");
        }
        // 普通黑点不被白边盖掉，它自己也不加白边；离得远的仍透明
        assert_eq!(px(&img, 1, 2), BLACK);
        assert_eq!(px(&img, 0, 2), CLEAR);
        assert_eq!(px(&img, 0, 0), CLEAR);
        assert_eq!(px(&img, 4, 2), CLEAR);
    }

    #[test]
    fn mono_arrow_no_outline() {
        // 没有反色像素时不加白边（XP 的箭头：黑边白芯）
        let and = [false, true, true, true];
        let xor = [false, false, false, false];
        let mask: Vec<u8> = and.iter().chain(xor.iter()).flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: 2, height: 2, hot_x: 0, hot_y: 0, color: None, mask: &mask }).unwrap();
        assert_eq!(img.rgba, [BLACK, CLEAR, CLEAR, CLEAR].concat());
    }

    #[test]
    fn color_with_alpha() {
        // 32 位带 alpha：BGRA 换成 RGBA，alpha 照搬（不预乘），掩码不管
        let color = [10u8, 20, 30, 128, 0, 0, 0, 0, 1, 2, 3, 255, 255, 255, 255, 64];
        let mask: Vec<u8> = [true, true, false, false].iter().flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: 2, height: 2, hot_x: 0, hot_y: 1, color: Some(&color), mask: &mask }).unwrap();
        assert_eq!(img.rgba, vec![30, 20, 10, 128, 0, 0, 0, 0, 3, 2, 1, 255, 255, 255, 255, 64]);
        assert_eq!((img.hot_x, img.hot_y), (0, 1));
    }

    #[test]
    fn color_without_alpha_uses_mask() {
        // alpha 全 0：按掩码。掩码 0 画颜色；掩码 1 + 黑 = 透明；掩码 1 + 非黑 = 反色（黑 + 白边）
        let (w, h) = (3usize, 1usize);
        let color = [0x11u8, 0x22, 0x33, 0, 0, 0, 0, 0, 0x80, 0x80, 0x80, 0];
        let mask: Vec<u8> = [false, true, true].iter().flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: w as u32, height: h as u32, hot_x: 0, hot_y: 0, color: Some(&color), mask: &mask }).unwrap();
        assert_eq!(px(&img, 0, 0), [0x33, 0x22, 0x11, 255]);
        assert_eq!(px(&img, 1, 0), WHITE, "挨着反色像素的透明处是白边");
        assert_eq!(px(&img, 2, 0), BLACK);
    }

    #[test]
    fn hotspot_clamped_and_bad_input() {
        let mask: Vec<u8> = [false; 8].iter().flat_map(|&b| m(b)).collect();
        let img = convert(&Bitmaps { width: 2, height: 2, hot_x: 9, hot_y: 9, color: None, mask: &mask }).unwrap();
        assert_eq!((img.hot_x, img.hot_y), (1, 1));
        // 数据不够、尺寸为 0
        assert!(convert(&Bitmaps { width: 2, height: 2, hot_x: 0, hot_y: 0, color: None, mask: &mask[..16] }).is_none());
        assert!(convert(&Bitmaps { width: 2, height: 2, hot_x: 0, hot_y: 0, color: Some(&[0; 8]), mask: &mask }).is_none());
        assert!(convert(&Bitmaps { width: 0, height: 2, hot_x: 0, hot_y: 0, color: None, mask: &mask }).is_none());
    }

    #[test]
    fn large_cursor_shrinks() {
        // 512x300 的彩色光标：左半不透明红、右半透明；缩到 256x150，热点跟着缩
        let (w, h) = (512usize, 300usize);
        let mut color = vec![0u8; w * h * 4];
        for y in 0..h {
            for x in 0..w / 2 {
                color[(y * w + x) * 4..][..4].copy_from_slice(&[0, 0, 255, 255]);
            }
        }
        let mask = vec![0u8; w * h * 4];
        let img = convert(&Bitmaps { width: w as u32, height: h as u32, hot_x: 300, hot_y: 299, color: Some(&color), mask: &mask }).unwrap();
        assert!(img.valid());
        assert_eq!((img.width, img.height), (256, 150));
        assert_eq!((img.hot_x, img.hot_y), (150, 149));
        assert_eq!(px(&img, 10, 10), [255, 0, 0, 255]);
        assert_eq!(px(&img, 200, 10)[3], 0);
    }
}
