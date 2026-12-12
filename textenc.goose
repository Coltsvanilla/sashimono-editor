// 指物エディター: 文字コードと改行の変換 (純粋な Goose)
//
// 内部の文字列は、いつも UTF-8 で、改行は LF。ファイルを読むときと書くときだけ、ここで変換する。
//
//   文字コード: 0 UTF-8, 1 UTF-8 (BOM つき), 2 Shift_JIS (CP932), 3 EUC-JP, 4 UTF-16 LE (BOM つき), 5 UTF-16 BE (BOM つき)
//   改行:       0 LF, 1 CRLF, 2 CR
//
// Shift_JIS の表: cp932.tbl は、CP932 の 2 バイトの文字を Unicode にする表
// (先頭バイト 0x81〜0xFC × 後ろのバイト 0x40〜0xFC の u16 リトルエンディアン。46,872 バイト。0 は「ない」)。
// 書くときは、この表を逆にした表(Unicode → CP932)を作って使う。
// EUC-JP は、JIS X 0208 の部分だけ(Shift_JIS の表から、計算で変換する。3 バイトの JIS X 0212 は扱わない)。

import std;
import binary;

let ENC_UTF8 = 0;
let ENC_UTF8_BOM = 1;
let ENC_CP932 = 2;
let ENC_EUCJP = 3;
let ENC_UTF16LE = 4;
let ENC_UTF16BE = 5;
let ENC_COUNT = 6;

let TBL_LEADS = 124;
let TBL_TRAILS = 189;
let TBL_SIZE = 46872;

fn enc_name(e: i64) -> u8[:] {
    if e == ENC_UTF8 { return "UTF-8"; }
    if e == ENC_UTF8_BOM { return "UTF-8 (BOM)"; }
    if e == ENC_CP932 { return "Shift_JIS"; }
    if e == ENC_EUCJP { return "EUC-JP"; }
    if e == ENC_UTF16LE { return "UTF-16 LE"; }
    if e == ENC_UTF16BE { return "UTF-16 BE"; }
    return "?";
}

fn eol_name(e: i64) -> u8[:] {
    if e == 1 { return "CRLF"; }
    if e == 2 { return "CR"; }
    return "LF";
}

fn tbl_at(tbl: const u8[:], i: i64) -> i64 {
    let v, ok = binary::read_u16le(tbl, i * 2);
    if ok { v } else { 0 }
}

// Unicode → CP932 の逆の表を作る(65536 個。0 は「ない」。表の若い番号を先に取る)
fn build_reverse(tbl: const u8[:], rev: u16[>..]&) {
    rev.clear();
    rev.resize(65536, 0);
    var i = TBL_LEADS * TBL_TRAILS - 1;
    while i >= 0 {
        let cp = tbl_at(tbl, i);
        if cp > 0 && cp < 65536 {
            let lead = i / TBL_TRAILS + 0x81;
            let trail = i % TBL_TRAILS + 0x40;
            rev[cp] = (lead * 256 + trail) as u16;
        }
        i--;
    }
}

// UTF-8 として正しい並びか
fn valid_utf8(s: const u8[:]) -> bool {
    var i = 0;
    while i < s.len {
        let c = s[i] as i64;
        if c < 0x80 { i++; continue; }
        var n = 0;
        var cp = 0;
        if c >= 0xC2 && c <= 0xDF { n = 1; cp = c & 0x1F; }
        else if c >= 0xE0 && c <= 0xEF { n = 2; cp = c & 0x0F; }
        else if c >= 0xF0 && c <= 0xF4 { n = 3; cp = c & 0x07; }
        else { return false; }
        guard i + n < s.len else { return false; }
        var k = 1;
        while k <= n {
            let t = s[i + k] as i64;
            guard t >= 0x80 && t <= 0xBF else { return false; }
            cp = cp * 64 + (t & 0x3F);
            k++;
        }
        if n == 2 && cp < 0x800 { return false; }
        if n == 3 && (cp < 0x10000 || cp > 0x10FFFF) { return false; }
        if cp >= 0xD800 && cp <= 0xDFFF { return false; }
        i += n + 1;
    }
    return true;
}

fn push_cp(out: u8[>..]&, cp: i64) {
    if cp < 0x80 {
        out.push(cp as u8);
    } else if cp < 0x800 {
        out.push((0xC0 | (cp >> 6)) as u8);
        out.push((0x80 | (cp & 0x3F)) as u8);
    } else if cp < 0x10000 {
        out.push((0xE0 | (cp >> 12)) as u8);
        out.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
        out.push((0x80 | (cp & 0x3F)) as u8);
    } else {
        out.push((0xF0 | (cp >> 18)) as u8);
        out.push((0x80 | ((cp >> 12) & 0x3F)) as u8);
        out.push((0x80 | ((cp >> 6) & 0x3F)) as u8);
        out.push((0x80 | (cp & 0x3F)) as u8);
    }
}

// CP932 → UTF-8 (out に足す)。表にない並びがあれば false
fn decode_cp932(s: const u8[:], tbl: const u8[:], out: u8[>..]&) -> bool {
    var i = 0;
    while i < s.len {
        let b = s[i] as i64;
        if b < 0x80 {
            out.push(b as u8);
            i++;
        } else if b >= 0xA1 && b <= 0xDF {
            push_cp(out, 0xFF61 + (b - 0xA1));
            i++;
        } else if (b >= 0x81 && b <= 0x9F) || (b >= 0xE0 && b <= 0xFC) {
            guard i + 1 < s.len else { return false; }
            let t = s[i + 1] as i64;
            guard t >= 0x40 && t <= 0xFC else { return false; }
            let cp = tbl_at(tbl, (b - 0x81) * TBL_TRAILS + (t - 0x40));
            guard cp > 0 else { return false; }
            push_cp(out, cp);
            i += 2;
        } else {
            return false;
        }
    }
    return true;
}

// EUC-JP の 2 バイトを CP932 の 2 バイトに(JIS X 0208 の部分)
fn euc_to_sjis(e1: i64, e2: i64) -> i64 {
    let j1 = e1 & 0x7F;
    let j2 = e2 & 0x7F;
    if j1 < 0x21 || j1 > 0x7E || j2 < 0x21 || j2 > 0x7E { return -1; }
    var s1 = ((j1 - 0x21) >> 1) + 0x81;
    if s1 > 0x9F { s1 += 0x40; }
    var s2 = 0;
    if (j1 & 1) == 1 {
        s2 = j2 + 0x1F;
        if s2 >= 0x7F { s2++; }
    } else {
        s2 = j2 + 0x7E;
    }
    return s1 * 256 + s2;
}

// CP932 の 2 バイトを EUC-JP の 2 バイトに。JIS X 0208 の外(NEC、IBM の拡張)は -1
fn sjis_to_euc(s1: i64, s2: i64) -> i64 {
    if !((s1 >= 0x81 && s1 <= 0x84) || (s1 >= 0x88 && s1 <= 0x9F) || (s1 >= 0xE0 && s1 <= 0xEA)) { return -1; }
    let s1a = if s1 <= 0x9F { s1 - 0x81 } else { s1 - 0xC1 };
    var j1 = 0;
    var j2 = 0;
    if s2 >= 0x9F {
        j1 = s1a * 2 + 0x22;
        j2 = s2 - 0x7E;
    } else {
        j1 = s1a * 2 + 0x21;
        j2 = s2 - (if s2 >= 0x80 { 0x20 } else { 0x1F });
    }
    if j1 < 0x21 || j1 > 0x7E || j2 < 0x21 || j2 > 0x7E { return -1; }
    return (j1 | 0x80) * 256 + (j2 | 0x80);
}

fn decode_eucjp(s: const u8[:], tbl: const u8[:], out: u8[>..]&) -> bool {
    var i = 0;
    while i < s.len {
        let b = s[i] as i64;
        if b < 0x80 {
            out.push(b as u8);
            i++;
        } else if b == 0x8E {
            guard i + 1 < s.len else { return false; }
            let k = s[i + 1] as i64;
            guard k >= 0xA1 && k <= 0xDF else { return false; }
            push_cp(out, 0xFF61 + (k - 0xA1));
            i += 2;
        } else if b >= 0xA1 && b <= 0xFE {
            guard i + 1 < s.len else { return false; }
            let sj = euc_to_sjis(b, s[i + 1] as i64);
            guard sj > 0 else { return false; }
            let s1 = sj / 256;
            let s2 = sj % 256;
            guard s2 >= 0x40 && s2 <= 0xFC && s1 >= 0x81 && s1 <= 0xFC else { return false; }
            let cp = tbl_at(tbl, (s1 - 0x81) * TBL_TRAILS + (s2 - 0x40));
            guard cp > 0 else { return false; }
            push_cp(out, cp);
            i += 2;
        } else {
            return false;
        }
    }
    return true;
}

fn decode_utf16(s: const u8[:], big: bool, out: u8[>..]&) -> bool {
    guard s.len % 2 == 0 else { return false; }
    var i = 0;
    while i < s.len {
        var u = 0;
        if big { u = (s[i] as i64) * 256 + (s[i + 1] as i64); }
        else { u = (s[i + 1] as i64) * 256 + (s[i] as i64); }
        i += 2;
        if u >= 0xD800 && u <= 0xDBFF {
            guard i + 1 < s.len else { return false; }
            var v = 0;
            if big { v = (s[i] as i64) * 256 + (s[i + 1] as i64); }
            else { v = (s[i + 1] as i64) * 256 + (s[i] as i64); }
            guard v >= 0xDC00 && v <= 0xDFFF else { return false; }
            i += 2;
            push_cp(out, 0x10000 + ((u - 0xD800) << 10) + (v - 0xDC00));
        } else if u >= 0xDC00 && u <= 0xDFFF {
            return false;
        } else {
            push_cp(out, u);
        }
    }
    return true;
}

// 文字コードを調べる。BOM、UTF-8 として正しいか、Shift_JIS として読めるか、EUC-JP として読めるか、の順。
// 判定できなければ -1。skip は、BOM の長さ。
fn detect(raw: const u8[:], tbl: const u8[:], skip: i64&) -> i64 {
    skip = 0;
    if raw.len >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF { skip = 3; return ENC_UTF8_BOM; }
    if raw.len >= 2 && raw[0] == 0xFF && raw[1] == 0xFE { skip = 2; return ENC_UTF16LE; }
    if raw.len >= 2 && raw[0] == 0xFE && raw[1] == 0xFF { skip = 2; return ENC_UTF16BE; }
    if valid_utf8(raw) { return ENC_UTF8; }
    var tmp: u8[>..] = [];
    if decode_cp932(raw, tbl, tmp) { return ENC_CP932; }
    tmp.clear();
    if decode_eucjp(raw, tbl, tmp) { return ENC_EUCJP; }
    return -1;
}

// ファイルの中身 raw を、UTF-8 で改行 LF の文字列にして out に入れる。
// enc: -1 なら自動で判定、0 以上ならその文字コードで読む。
// 成功すると、info[0] に文字コード、info[1] に元の改行 (0 LF, 1 CRLF, 2 CR)。失敗は false で、理由を err に。
fn decode_file(raw: const u8[:], enc: i64, tbl: const u8[:], out: u8[>..]&, info: i64[2]&, err: u8[>..]&) -> bool {
    var skip = 0;
    var e = enc;
    if enc < 0 {
        e = detect(raw, tbl, skip);
        if e < 0 { err.append("文字コードを判定できません"); return false; }
    } else {
        var sk = 0;
        let found = detect(raw, tbl, sk);
        if (e == ENC_UTF8_BOM && found == ENC_UTF8_BOM) || ((e == ENC_UTF16LE || e == ENC_UTF16BE) && sk == 2) { skip = sk; }
    }
    if e != ENC_UTF16LE && e != ENC_UTF16BE {
        for b in raw {
            if b == 0 { err.append("文字ではないデータ(バイナリ)のようです"); return false; }
        }
    }
    let body = raw[skip..];
    var text: u8[>..] = [];
    var ok = true;
    if e == ENC_UTF8 || e == ENC_UTF8_BOM {
        ok = valid_utf8(body);
        if ok { text.append(body); }
    } else if e == ENC_CP932 {
        ok = decode_cp932(body, tbl, text);
    } else if e == ENC_EUCJP {
        ok = decode_eucjp(body, tbl, text);
    } else {
        ok = decode_utf16(body, e == ENC_UTF16BE, text);
    }
    if !ok { err.append("この文字コードとして読めません"); return false; }
    // 改行: 最初に見つかった種類を覚えて、全部 LF にする
    var eol = 0;
    var found = false;
    var i = 0;
    while i < text.len {
        let c = text[i];
        if c == '\r' {
            var k = 2;
            if i + 1 < text.len && text[i + 1] == '\n' { k = 1; }
            if !found { eol = k; found = true; }
            if k == 1 { i++; }
            out.push('\n');
        } else {
            if c == '\n' && !found { eol = 0; found = true; }
            out.push(c);
        }
        i++;
    }
    info[0] = e;
    info[1] = eol;
    return true;
}

// UTF-8 で改行 LF の text を、enc と eol のバイト列にして out に入れる。
// 戻り値: 0 成功、-2 その文字コードでは書けない文字がある(badpos に、その位置(バイト))
fn encode_text(text: const u8[:], enc: i64, eol: i64, rev: const u16[:], out: u8[>..]&, badpos: i64&) -> i64 {
    // 改行を直した UTF-8
    var nl: u8[>..] = [];
    if eol == 0 {
        nl.append(text);
    } else {
        for c in text {
            if c == '\n' {
                if eol == 1 { nl.push('\r'); nl.push('\n'); } else { nl.push('\r'); }
            } else {
                nl.push(c);
            }
        }
    }
    if enc == ENC_UTF8 { out.append(nl); return 0; }
    if enc == ENC_UTF8_BOM {
        out.push(0xEF); out.push(0xBB); out.push(0xBF);
        out.append(nl);
        return 0;
    }
    if enc == ENC_UTF16LE { out.push(0xFF); out.push(0xFE); }
    if enc == ENC_UTF16BE { out.push(0xFE); out.push(0xFF); }
    var i = 0;
    while i < nl.len {
        let c = nl[i] as i64;
        var cp = c;
        var n = 1;
        if c >= 0xF0 { cp = c & 0x07; n = 4; }
        else if c >= 0xE0 { cp = c & 0x0F; n = 3; }
        else if c >= 0xC0 { cp = c & 0x1F; n = 2; }
        var k = 1;
        while k < n && i + k < nl.len { cp = cp * 64 + ((nl[i + k] as i64) & 0x3F); k++; }
        if enc == ENC_CP932 || enc == ENC_EUCJP {
            if cp < 0x80 {
                out.push(cp as u8);
            } else if cp >= 0xFF61 && cp <= 0xFF9F {
                if enc == ENC_CP932 { out.push((0xA1 + (cp - 0xFF61)) as u8); }
                else { out.push(0x8E); out.push((0xA1 + (cp - 0xFF61)) as u8); }
            } else {
                var sj = 0;
                if cp < 65536 { sj = rev[cp] as i64; }
                if sj == 0 { badpos = i; return -2; }
                if enc == ENC_CP932 {
                    out.push((sj / 256) as u8);
                    out.push((sj % 256) as u8);
                } else {
                    let eu = sjis_to_euc(sj / 256, sj % 256);
                    if eu < 0 { badpos = i; return -2; }
                    out.push((eu / 256) as u8);
                    out.push((eu % 256) as u8);
                }
            }
        } else {
            // UTF-16
            var units: i64[2] = [cp, 0];
            var cnt = 1;
            if cp >= 0x10000 {
                let v = cp - 0x10000;
                units[0] = 0xD800 + (v >> 10);
                units[1] = 0xDC00 + (v & 0x3FF);
                cnt = 2;
            }
            var u = 0;
            while u < cnt {
                let w = units[u];
                if enc == ENC_UTF16BE { out.push((w >> 8) as u8); out.push((w & 0xFF) as u8); }
                else { out.push((w & 0xFF) as u8); out.push((w >> 8) as u8); }
                u++;
            }
        }
        i += n;
    }
    return 0;
}

// 変更の有無を調べるための、速いハッシュ (FNV-1a の 64 ビット。符号なしの計算で、結果は正の数にして返す)
fn text_hash(s: const u8[:]) -> i64 {
    var h: u64 = 1469598103934665603;
    for c in s {
        h = h ^ (c as u64);
        h = h * 1099511628211;
    }
    return (h & 0x7FFFFFFFFFFFFFFF) as i64;
}

// 文字の数(UTF-8 の先頭バイトの数)。end は、バイトの位置まで
fn char_count(s: const u8[:], end: i64) -> i64 {
    var c = 0;
    var i = 0;
    let e = if end > s.len { s.len } else { end };
    while i < e {
        if ((s[i] as i64) & 0xC0) != 0x80 { c++; }
        i++;
    }
    return c;
}

// 文字の番号(0 から)から、バイトの位置に
fn char_to_byte(s: const u8[:], chars: i64) -> i64 {
    var i = 0;
    var n = chars;
    while n > 0 && i < s.len {
        i++;
        while i < s.len && ((s[i] as i64) & 0xC0) == 0x80 { i++; }
        n--;
    }
    return i;
}

fn lower_ascii(c: u8) -> u8 {
    if c >= 'A' && c <= 'Z' { return c + 32; }
    return c;
}

// 検索。h の from から後ろ(dir >= 0)か手前(dir < 0)で、nd が見つかった位置(バイト)。なければ -1。
// ci が true なら、英字の大文字小文字を区別しない
fn find_bytes(h: const u8[:], nd: const u8[:], from: i64, dir: i64, ci: bool) -> i64 {
    if nd.len == 0 || nd.len > h.len { return -1; }
    var i = if dir >= 0 { (if from < 0 { 0 } else { from }) } else { (if from > h.len - nd.len { h.len - nd.len } else { from }) };
    while i >= 0 && i + nd.len <= h.len {
        var k = 0;
        if ci {
            while k < nd.len && lower_ascii(h[i + k]) == lower_ascii(nd[k]) { k++; }
        } else {
            while k < nd.len && h[i + k] == nd[k] { k++; }
        }
        if k == nd.len { return i; }
        if dir >= 0 { i++; } else { i--; }
    }
    return -1;
}
