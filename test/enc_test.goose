// textenc.goose の試験 (画面なし)。test/run-test.sh が、textenc.goose と同じ場所にコピーして作る
import std;
import os;
import textenc;

var fails = 0;
var passes = 0;

fn check(name: const u8[:], cond: bool) {
    if cond { passes++; } else { fails++; print("FAIL: ", name); }
}

fn same(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    var i = 0;
    while i < a.len { if a[i] != b[i] { return false; } i++; }
    return true;
}

fn main() {
    var tbl: u8[>..] = [];
    guard read_file("cp932.tbl", tbl) else { print("cannot read cp932.tbl"); exit(2); }
    check("table size", tbl.len == TBL_SIZE);
    var rev: u16[>..] = [];
    build_reverse(tbl, rev);

    var info: i64[2] = [0, 0];
    var out: u8[>..] = [];
    var err: u8[>..] = [];

    // UTF-8、LF
    var raw: u8[>..] = [];
    raw.append("hello\nworld\n");
    check("utf8 lf", decode_file(raw, -1, tbl, out, info, err) && same(out, "hello\nworld\n") && info[0] == 0 && info[1] == 0);

    // UTF-8、日本語、CRLF
    raw.clear(); out.clear();
    raw.append("日本語\r\nテスト\r\n");
    check("utf8 crlf", decode_file(raw, -1, tbl, out, info, err) && same(out, "日本語\nテスト\n") && info[0] == 0 && info[1] == 1);

    // CR だけ
    raw.clear(); out.clear();
    raw.append("a\rb\r");
    check("cr", decode_file(raw, -1, tbl, out, info, err) && same(out, "a\nb\n") && info[1] == 2);

    // BOM つき UTF-8
    raw.clear(); out.clear();
    raw.push(0xEF); raw.push(0xBB); raw.push(0xBF); raw.append("abc");
    check("bom", decode_file(raw, -1, tbl, out, info, err) && same(out, "abc") && info[0] == 1);

    // Shift_JIS: こんにちは
    raw.clear(); out.clear();
    for b in [0x82, 0xB1, 0x82, 0xF1, 0x82, 0xC9, 0x82, 0xBF, 0x82, 0xCD] { raw.push(b as u8); }
    check("sjis decode", decode_file(raw, -1, tbl, out, info, err) && same(out, "こんにちは") && info[0] == 2);

    // EUC-JP: こんにちは
    raw.clear(); out.clear();
    for b in [0xA4, 0xB3, 0xA4, 0xF3, 0xA4, 0xCB, 0xA4, 0xC1, 0xA4, 0xCF] { raw.push(b as u8); }
    // EUC-JP は Shift_JIS としても読めてしまうことがあるので、指定して読む
    check("eucjp decode", decode_file(raw, 3, tbl, out, info, err) && same(out, "こんにちは") && info[0] == 3);

    // 書く: Shift_JIS
    var enc: u8[>..] = [];
    var bad = -1;
    check("sjis encode", encode_text("こんにちは\n漢字", 2, 1, rev, enc, bad) == 0);
    var expect: u8[>..] = [];
    for b in [0x82, 0xB1, 0x82, 0xF1, 0x82, 0xC9, 0x82, 0xBF, 0x82, 0xCD, 0x0D, 0x0A] { expect.push(b as u8); }
    check("sjis bytes", enc.len > 12 && same(enc[..12], expect));
    // 読み直す
    out.clear();
    check("sjis roundtrip", decode_file(enc, -1, tbl, out, info, err) && same(out, "こんにちは\n漢字") && info[0] == 2 && info[1] == 1);

    // 書く: EUC-JP
    enc.clear(); out.clear();
    check("eucjp encode", encode_text("こんにちは\n漢字", 3, 0, rev, enc, bad) == 0);
    check("eucjp bytes", enc.len > 10 && enc[0] == 0xA4 && enc[1] == 0xB3 && enc[2] == 0xA4 && enc[3] == 0xF3);
    check("eucjp roundtrip", decode_file(enc, 3, tbl, out, info, err) && same(out, "こんにちは\n漢字"));

    // 半角カナ
    enc.clear(); out.clear();
    check("kana encode", encode_text("ｱｲｳ", 2, 0, rev, enc, bad) == 0 && enc.len == 3 && enc[0] == 0xB1);
    check("kana decode", decode_file(enc, 2, tbl, out, info, err) && same(out, "ｱｲｳ"));

    // UTF-16
    enc.clear(); out.clear();
    check("utf16le encode", encode_text("aあ😀", 4, 0, rev, enc, bad) == 0);
    check("utf16le roundtrip", decode_file(enc, -1, tbl, out, info, err) && same(out, "aあ😀") && info[0] == 4);
    enc.clear(); out.clear();
    check("utf16be encode", encode_text("aあ😀\nb", 5, 1, rev, enc, bad) == 0);
    check("utf16be roundtrip", decode_file(enc, -1, tbl, out, info, err) && same(out, "aあ😀\nb") && info[0] == 5 && info[1] == 1);

    // Shift_JIS に書けない文字(絵文字)
    enc.clear();
    bad = -1;
    check("emoji not encodable", encode_text("abc 😀", 2, 0, rev, enc, bad) == -2 && bad == 4);

    // バイナリは断る
    raw.clear(); out.clear(); err.clear();
    raw.push('a'); raw.push(0); raw.push('b');
    check("binary refused", !decode_file(raw, -1, tbl, out, info, err));

    // 壊れた UTF-8 を UTF-8 と指定して読む → 断る。自動なら Shift_JIS と判定する
    raw.clear(); out.clear(); err.clear();
    raw.push(0x82); raw.push(0xB1);
    check("bad utf8 refused", !decode_file(raw, 0, tbl, out, info, err));
    err.clear();
    check("auto sjis", decode_file(raw, -1, tbl, out, info, err) && same(out, "こ") && info[0] == 2);

    // 空
    raw.clear(); out.clear();
    check("empty", decode_file(raw, -1, tbl, out, info, err) && out.len == 0 && info[0] == 0);

    // 文字と位置
    check("char_to_byte", char_to_byte("aあb", 2) == 4);
    check("char_count", char_count("aあb", 4) == 2);

    // 検索
    check("find fwd", find_bytes("one two Three two", "two", 0, 1, false) == 4);
    check("find fwd 2", find_bytes("one two Three two", "two", 5, 1, false) == 14);
    check("find back", find_bytes("one two Three two", "two", 13, -1, false) == 4);
    check("case sensitive", find_bytes("one two Three two", "three", 0, 1, false) == -1);
    check("case insensitive", find_bytes("one two Three two", "three", 0, 1, true) == 8);
    check("not found", find_bytes("one two", "zzz", 0, 1, false) == -1);

    // ハッシュ
    check("hash differs", text_hash("a") != text_hash("b"));
    check("hash stable", text_hash("abc") == text_hash("abc"));
    check("hash positive", text_hash("abc") >= 0);

    print(passes, " PASS, ", fails, " FAIL");
    if fails > 0 { exit(1); }
}
