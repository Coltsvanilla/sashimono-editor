// 指物エディター: 日本語のテキストエディター (Goose)
//
// メモ帳のように使える、タブつきのエディター。窓 (gfx) と操作 (ui) と編集 (ui の text editor) は Goose の部品で、
// 文字コード (UTF-8、Shift_JIS、EUC-JP、UTF-16) と改行の変換は textenc.goose にある。
//
//   sashimono-editor [ファイル ...]
//   試験用: --frames N (N フレームで終わる)、--shot 出力.png (最後の画面を保存)、--type 文字 (打ち込んだことにする)、
//           --find 文字 / --replace 文字 (検索と置換の欄を開く)、--dialog open|saveas|goto|close (その画面を開く)
//
// キー: Ctrl+N 新規  Ctrl+O 開く  Ctrl+S 保存  Ctrl+Shift+S 名前を付けて保存  Ctrl+W タブを閉じる  Ctrl+Q 終わる
//       Ctrl+F 検索  Ctrl+H 置換  F3 / Shift+F3 次 / 前を検索  Ctrl+G 行へ移動  Ctrl+Tab / Ctrl+PageDown 次のタブ
//       Ctrl+Z 元に戻す  Ctrl+Y (Ctrl+Shift+Z) やり直し  Ctrl+C / X / V コピー・切り取り・貼り付け  Ctrl+A すべて選択

import std;
import os;
import gfx;
import ui;
import textenc;

let FONT_PATH = "/usr/share/fonts/noto-cjk/NotoSansMonoCJKjp-Regular.otf";
let TABLE_PATH = "/usr/share/sashimono-editor/cp932.tbl";
let TITLE = "指物エディター";
let MAX_TABS = 24;

// 文字列の入れ物 (大きさの決まった入れ物なら、配列に入れて番号で取り出せる)
struct Path { s: u8[..1024] }
struct Entry { name: u8[..300], dir: bool }

struct Tab {
    ed: ui::TextEdit,
    path: Path,          // 空なら、まだ名前がない
    num: i64,            // 「無題 N」の N
    enc: i64,            // 保存する文字コード (textenc の ENC_*)
    eol: i64,            // 保存する改行 (0 LF, 1 CRLF, 2 CR)
    saved_hash: i64,     // 開いた(保存した)ときの中身のハッシュ
    dirty: bool,         // 変更がある
}

root struct App {
    tabs: Tab[>..],
    cur: i64,
    tbl: u8[>..],        // cp932.tbl
    rev: u16[>..],       // 逆の表
    next_untitled: i64,
    msg: u8[>..],
    msg_t: f64,
    line: i64,
    col: i64,
    chars: i64,
}

fn same(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    var i = 0;
    while i < a.len { if a[i] != b[i] { return false; } i++; }
    return true;
}

fn path_of(a: const u8[:], b: const u8[:], c: const u8[:]) -> Path {
    var p = Path { s: [] };
    if a.len + b.len + c.len <= 1000 {
        p.s.append(a);
        p.s.append(b);
        p.s.append(c);
    }
    return p;
}

// 最後の '/' までを除いた名前
fn base_name(path: const u8[:]) -> u8[:] {
    var i = path.len;
    while i > 0 {
        if path[i - 1] == '/' { return path[i..]; }
        i--;
    }
    return path[..];
}

// 最後の '/' の手前までのフォルダー。なければ "."
fn dir_name(path: const u8[:]) -> u8[:] {
    var i = path.len;
    while i > 0 {
        if path[i - 1] == '/' {
            if i == 1 { return path[..1]; }
            return path[..i - 1];
        }
        i--;
    }
    return ".";
}

fn say(app: App&, m: const u8[:]) {
    app.msg.clear();
    app.msg.append(m);
    app.msg_t = gfx::time();
}

fn tab_name(app: App&, i: i64, out: u8[>..]&) {
    if app.tabs[i].path.s.len == 0 {
        out.append("無題 ");
        format(out, app.tabs[i].num);
    } else {
        out.append(base_name(app.tabs[i].path.s));
    }
}

fn new_tab(app: App&) -> i64 {
    let e = ui::create_text_edit();
    ui::set_mode(e, ui::TEXT_EDIT_MODE_INSERT);
    app.next_untitled++;
    app.tabs.push(Tab { ed: e, path: Path { s: [] }, num: app.next_untitled, enc: 0, eol: 0,
                        saved_hash: text_hash(""), dirty: false });
    app.cur = app.tabs.len - 1;
    return app.cur;
}

// 今の位置(行と列)と、変更の有無を調べ直す
fn refresh(app: App&) {
    let i = app.cur;
    if i < 0 || i >= app.tabs.len { return; }
    let text = ui::text(app.tabs[i].ed);
    app.tabs[i].dirty = text_hash(text) != app.tabs[i].saved_hash;
    let st = ui::state(app.tabs[i].ed);
    let at = char_to_byte(text, st.cursor);
    var line = 1;
    var ls = 0;
    var k = 0;
    while k < at && k < text.len {
        if text[k] == '\n' { line++; ls = k + 1; }
        k++;
    }
    app.line = line;
    app.col = char_count(text[ls..], at - ls) + 1;
    app.chars = st.length;
}

// 開く。idx の tab に読み込む。成功なら true
fn load_into(app: App&, idx: i64, path: const u8[:], enc: i64) -> bool {
    var raw: u8[>..] = [];
    if !read_file(path, raw) {
        say(app, str("開けません: ", base_name(path)));
        return false;
    }
    var out: u8[>..] = [];
    var err: u8[>..] = [];
    var info: i64[2] = [0, 0];
    if !decode_file(raw, enc, app.tbl, out, info, err) {
        say(app, str(base_name(path), ": ", err));
        return false;
    }
    ui::set_text(app.tabs[idx].ed, out);
    ui::set_mode(app.tabs[idx].ed, ui::TEXT_EDIT_MODE_INSERT);
    app.tabs[idx].enc = info[0];
    app.tabs[idx].eol = info[1];
    app.tabs[idx].saved_hash = text_hash(out);
    app.tabs[idx].dirty = false;
    app.tabs[idx].path = path_of(path, "", "");
    return true;
}

// ファイルを、新しい tab(または、空のままの「無題」の tab)で開く
fn open_file(app: App&, path: const u8[:]) -> bool {
    var i = 0;
    while i < app.tabs.len {
        if same(app.tabs[i].path.s, path) { app.cur = i; return true; }
        i++;
    }
    if app.tabs.len >= MAX_TABS { say(app, "タブが多すぎます"); return false; }
    var idx = -1;
    if app.cur >= 0 && app.cur < app.tabs.len {
        let t = ui::state(app.tabs[app.cur].ed);
        if app.tabs[app.cur].path.s.len == 0 && !app.tabs[app.cur].dirty && t.length == 0 { idx = app.cur; }
    }
    var created = false;
    if idx < 0 { idx = new_tab(app); created = true; }
    if load_into(app, idx, path, -1) {
        app.cur = idx;
        say(app, str("開きました: ", base_name(path)));
        return true;
    }
    if created {
        ui::destroy(app.tabs[idx].ed);
        remove_at(app.tabs, idx);
        if app.cur >= app.tabs.len { app.cur = app.tabs.len - 1; }
    }
    return false;
}

// 保存。path が空なら、tab の今の名前に
fn save_tab(app: App&, i: i64, path: const u8[:]) -> bool {
    var target: u8[>..] = [];
    if path.len > 0 { target.append(path); } else { target.append(app.tabs[i].path.s); }
    if target.len == 0 { return false; }
    let text = ui::text(app.tabs[i].ed);
    var out: u8[>..] = [];
    var bad = -1;
    let r = encode_text(text, app.tabs[i].enc, app.tabs[i].eol, app.rev, out, bad);
    if r == -2 {
        say(app, str("この文字コード(", enc_name(app.tabs[i].enc), ")では書けない文字があります。「文字コード」で UTF-8 に変えてください"));
        return false;
    }
    if !write_file_atomic(target, out) {
        say(app, str("保存できません: ", base_name(target)));
        return false;
    }
    app.tabs[i].path = path_of(target, "", "");
    app.tabs[i].saved_hash = text_hash(text);
    app.tabs[i].dirty = false;
    say(app, str("保存しました: ", base_name(target)));
    return true;
}

// tab を閉じる(変更の確認は、呼ぶ前に済ませる)。最後の tab を閉じたら、空の tab を 1 つ作る
fn close_tab(app: App&, i: i64) {
    ui::destroy(app.tabs[i].ed);
    remove_at(app.tabs, i);
    if app.tabs.len == 0 { new_tab(app); return; }
    if app.cur > i { app.cur--; }
    if app.cur >= app.tabs.len { app.cur = app.tabs.len - 1; }
}

// 検索。見つけたら、そこを選ぶ
fn do_find(app: App&, needle: const u8[:], dir: i64, ci: bool) -> bool {
    if needle.len == 0 { return false; }
    let i = app.cur;
    let text = ui::text(app.tabs[i].ed);
    let st = ui::state(app.tabs[i].ed);
    var lo = st.select_start;
    var hi = st.select_end;
    if lo > hi { let t = lo; lo = hi; hi = t; }
    let from = if dir >= 0 { char_to_byte(text, hi) } else { char_to_byte(text, lo) - 1 };
    var pos = find_bytes(text, needle, from, dir, ci);
    var wrapped = false;
    if pos < 0 {
        pos = find_bytes(text, needle, if dir >= 0 { 0 } else { text.len }, dir, ci);
        wrapped = true;
    }
    if pos < 0 { say(app, "見つかりません"); return false; }
    let s = char_count(text, pos);
    let e = s + char_count(needle, needle.len);
    ui::set_cursor(app.tabs[i].ed, e, s, e);
    if wrapped { say(app, "先頭から探しなおしました"); }
    return true;
}

// 選んでいる部分が検索の言葉と同じなら、置き換える
fn replace_here(app: App&, needle: const u8[:], repl: const u8[:], ci: bool) -> bool {
    if needle.len == 0 { return false; }
    let i = app.cur;
    let text = ui::text(app.tabs[i].ed);
    let st = ui::state(app.tabs[i].ed);
    var lo = st.select_start;
    var hi = st.select_end;
    if lo > hi { let t = lo; lo = hi; hi = t; }
    if lo == hi { return false; }
    let a = char_to_byte(text, lo);
    let b = char_to_byte(text, hi);
    if b - a != needle.len { return false; }
    if find_bytes(text[a..b], needle, 0, 1, ci) != 0 { return false; }
    ui::textedit_delete_selection(app.tabs[i].ed);
    ui::textedit_text(app.tabs[i].ed, repl);
    return true;
}

// すべて置き換える(元に戻すのは、まとめて 1 回)
fn replace_all(app: App&, needle: const u8[:], repl: const u8[:], ci: bool) {
    if needle.len == 0 { return; }
    let i = app.cur;
    let text = ui::text(app.tabs[i].ed);
    var out: u8[>..] = [];
    var n = 0;
    var at = 0;
    while at <= text.len {
        let p = find_bytes(text, needle, at, 1, ci);
        if p < 0 { break; }
        out.append(text[at..p]);
        out.append(repl);
        at = p + needle.len;
        n++;
    }
    if n == 0 { say(app, "見つかりません"); return; }
    out.append(text[at..]);
    ui::textedit_select_all(app.tabs[i].ed);
    ui::textedit_paste(app.tabs[i].ed, out);
    say(app, str(n, " か所を置き換えました"));
}

// 行 n の先頭に移る
fn goto_line(app: App&, n: i64) {
    let i = app.cur;
    let text = ui::text(app.tabs[i].ed);
    var line = 1;
    var k = 0;
    while line < n && k < text.len {
        if text[k] == '\n' { line++; }
        k++;
    }
    let c = char_count(text, k);
    ui::set_cursor(app.tabs[i].ed, c, c, c);
}

// 開く・保存の画面のための、フォルダーの中身 (フォルダーが先。隠しファイルは出さない)
fn scan_dir(cwd: const u8[:], entries: Entry[>..]&) {
    entries.clear();
    var names: u8[>..] = [];
    if !list_dir(cwd, names) { return; }
    each_split(names, '\n') {
        if it.len > 0 && it.len < 290 && it[0] != '.' && is_dir(str(cwd, "/", it)) {
            var e = Entry { name: [], dir: true };
            e.name.append(it);
            entries.push(e);
        }
    };
    each_split(names, '\n') {
        if it.len > 0 && it.len < 290 && it[0] != '.' && !is_dir(str(cwd, "/", it)) {
            var e = Entry { name: [], dir: false };
            e.name.append(it);
            entries.push(e);
        }
    };
}

// 変更の残った tab を、あとで取り戻せるように、保存して終わる(窓の × で終わるとき)
fn save_recovery(app: App&) {
    var home: u8[>..] = [];
    if !env("HOME", home) || home.len == 0 { return; }
    var dir: u8[>..] = [];
    dir.append(home);
    dir.append("/.cache");
    make_dir(dir);
    dir.append("/sashimono-editor");
    make_dir(dir);
    var i = 0;
    while i < app.tabs.len {
        if app.tabs[i].dirty {
            var name: u8[>..] = [];
            tab_name(app, i, name);
            let text = ui::text(app.tabs[i].ed);
            write_file_atomic(str(dir, "/recovered-", name, ".txt"), text);
        }
        i++;
    }
}

fn main() {
    var frames = -1;
    var shot: u8[>..] = [];
    var type_text: u8[>..] = [];
    var find_arg: u8[>..] = [];
    var repl_arg: u8[>..] = [];
    var start_dialog: u8[>..] = [];
    var files: Path[>..] = [];
    let argv = args();
    var ai = 1;
    while ai < argv.len {
        if argv[ai] == "--frames" && ai + 1 < argv.len {
            let n, ok = parse_int(argv[ai + 1]);
            if ok { frames = n; }
            ai += 2;
        } else if argv[ai] == "--shot" && ai + 1 < argv.len {
            shot.append(argv[ai + 1]); ai += 2;
        } else if argv[ai] == "--type" && ai + 1 < argv.len {
            type_text.append(argv[ai + 1]); ai += 2;
        } else if argv[ai] == "--find" && ai + 1 < argv.len {
            find_arg.append(argv[ai + 1]); ai += 2;
        } else if argv[ai] == "--replace" && ai + 1 < argv.len {
            repl_arg.append(argv[ai + 1]); ai += 2;
        } else if argv[ai] == "--dialog" && ai + 1 < argv.len {
            start_dialog.append(argv[ai + 1]); ai += 2;
        } else {
            files.push(path_of(argv[ai], "", ""));
            ai++;
        }
    }

    var app = App { tabs: [], cur: -1, tbl: [], rev: [], next_untitled: 0, msg: [], msg_t: -100.0,
                    line: 1, col: 1, chars: 0 };
    if !read_file(TABLE_PATH, app.tbl) { read_file("cp932.tbl", app.tbl); }
    if app.tbl.len == TBL_SIZE { build_reverse(app.tbl, app.rev); }
    else { app.tbl.clear(); app.tbl.resize(TBL_SIZE, 0); build_reverse(app.tbl, app.rev); say(app, "文字コードの表が読めません(Shift_JIS が使えません)"); }

    guard gfx::open(TITLE, 960, 640, gfx::WINDOW_RESIZABLE) else {
        write_stderr(str("gfx: ", gfx::error(), "\n"));
        return;
    }
    defer gfx::close();

    // --- ui: 日本語の等幅のフォント (Noto Sans Mono CJK JP)
    var scale: f32 = gfx::display_scale();
    if scale < 1.0 { scale = 1.0; }
    let atlas = ui::create_font_atlas();
    defer ui::destroy(atlas);
    let ranges: u32[28] = [32, 126, 160, 255, 8192, 8303, 8592, 8703, 8704, 8959, 9312, 9471, 9472, 9599, 9632, 9727,
                           12288, 12543, 12800, 13311, 65280, 65519, 19968, 40879, 9728, 9983, 8448, 8527];
    let font = ui::add_font_from_file(atlas, FONT_PATH, 17.0, ui::FontConfig {}, ranges);
    var ctx = ui::Context { 0 };
    if font.id != 0 && ui::bake(atlas, scale) {
        ctx = ui::create_context(font);
        ui::set_scale(ctx, scale);
    }
    if ctx.id == 0 { ctx = ui::create(16.0, scale); }
    guard ctx.id != 0 else {
        write_stderr(str("ui: ", ui::error(), "\n"));
        return;
    }
    defer ui::destroy(ctx);

    // --- 最初の tab
    if files.len == 0 {
        new_tab(app);
    } else {
        for f in files { open_file(app, f.s); }
        if app.tabs.len == 0 { new_tab(app); }
        app.cur = 0;
    }
    if type_text.len > 0 { gfx::inject_text(type_text); }

    // --- 状態
    var dialog = 0;                      // 0 なし, 1 開く, 2 名前を付けて保存, 3 行へ移動, 4 閉じる前の確認
    var close_idx = -1;                  // 閉じる tab の番号 (-1: 全部。終わるとき)
    var quit = false;
    var find_mode = 0;                   // 0 なし, 1 検索, 2 置換
    var find_text: u8[..200] = [];
    var repl_text: u8[..200] = [];
    var find_ci = true;
    var focus_find = false;
    var wrap = true;
    var cwd: u8[>..] = [];
    var entries: Entry[>..] = [];
    var save_name: u8[..300] = [];
    var goto_text: u8[..20] = [];
    var drawn = 0;
    var need_refresh = true;
    var last_cur = -2;
    if find_arg.len > 0 { find_text.append(find_arg); find_mode = 1; }
    if repl_arg.len > 0 { repl_text.append(repl_arg); find_mode = 2; }
    if start_dialog == "open" || start_dialog == "saveas" {
        dialog = if start_dialog == "open" { 1 } else { 2 };
    } else if start_dialog == "goto" { dialog = 3; }
    else if start_dialog == "close" { dialog = 4; close_idx = app.cur; }
    if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
    if dialog == 1 || dialog == 2 { scan_dir(cwd, entries); }

    while gfx::frame() {
        ui::input_from_gfx(ctx);
        let size = gfx::screen_size();
        let sw = size.x as f32;
        let sh = size.y as f32;
        let su = ui::scale(ctx);
        let wu = sw / su;
        let hu = sh / su;

        // ---- 入力から、再計算が要るかを調べる
        for ev in gfx::events() {
            if ev.kind == gfx::EVENT_KEY || ev.kind == gfx::EVENT_TEXT || ev.kind == gfx::EVENT_MOUSE_BUTTON { need_refresh = true; }
            if ev.kind == gfx::EVENT_MOUSE_MOTION && gfx::mouse_down(gfx::MOUSE_LEFT) { need_refresh = true; }
        }
        if app.cur != last_cur { need_refresh = true; last_cur = app.cur; }

        // ---- ショートカット
        let ctrl = gfx::key_down("Left Ctrl") || gfx::key_down("Right Ctrl");
        let shift = gfx::key_down("Left Shift") || gfx::key_down("Right Shift");
        var act_new = false;
        var act_open = false;
        var act_save = false;
        var act_saveas = false;
        var act_close = false;
        var act_quit = false;
        if ctrl {
            if gfx::key_pressed("N") { act_new = true; }
            if gfx::key_pressed("O") { act_open = true; }
            if gfx::key_pressed("S") { if shift { act_saveas = true; } else { act_save = true; } }
            if gfx::key_pressed("W") { act_close = true; }
            if gfx::key_pressed("Q") { act_quit = true; }
            if gfx::key_pressed("F") { find_mode = 1; focus_find = true; }
            if gfx::key_pressed("H") { find_mode = 2; focus_find = true; }
            if gfx::key_pressed("G") { dialog = 3; goto_text.clear(); }
            if gfx::key_pressed("Tab") || gfx::key_pressed("PageDown") {
                if shift && gfx::key_pressed("Tab") { app.cur = (app.cur + app.tabs.len - 1) % app.tabs.len; }
                else { app.cur = (app.cur + 1) % app.tabs.len; }
            }
            if gfx::key_pressed("PageUp") { app.cur = (app.cur + app.tabs.len - 1) % app.tabs.len; }
            if gfx::key_pressed("Z") && shift { ui::textedit_redo(app.tabs[app.cur].ed); need_refresh = true; }
        }
        if gfx::key_pressed("F3") && find_text.len > 0 {
            do_find(app, find_text, if shift { -1 } else { 1 }, find_ci);
        }
        if gfx::key_pressed("Escape") {
            if dialog != 0 { dialog = 0; }
            else if find_mode != 0 { find_mode = 0; }
        }

        // ---- 操作の実行
        if act_new { new_tab(app); }
        if act_open && dialog == 0 {
            dialog = 1;
            cwd.clear();
            let cp = app.tabs[app.cur].path.s;
            if cp.len > 0 { cwd.append(dir_name(cp)); } else if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
            scan_dir(cwd, entries);
        }
        if act_saveas || (act_save && app.tabs[app.cur].path.s.len == 0) {
            if dialog == 0 {
                dialog = 2;
                cwd.clear();
                let cp = app.tabs[app.cur].path.s;
                if cp.len > 0 { cwd.append(dir_name(cp)); } else if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
                save_name.clear();
                if cp.len > 0 { save_name.append(base_name(cp)); } else { save_name.append("無題.txt"); }
                scan_dir(cwd, entries);
            }
        } else if act_save {
            save_tab(app, app.cur, "");
            need_refresh = true;
        }
        if act_close && dialog == 0 {
            if app.tabs[app.cur].dirty { dialog = 4; close_idx = app.cur; }
            else { close_tab(app, app.cur); need_refresh = true; }
        }
        if act_quit && dialog == 0 {
            var any = false;
            for t in app.tabs { if t.dirty { any = true; } }
            if any { dialog = 4; close_idx = -1; } else { quit = true; }
        }

        // ---- ui
        let menu_h: f32 = 34.0;
        let tabs_h: f32 = 36.0;
        let status_h: f32 = 30.0;
        var find_h: f32 = 0.0;
        if find_mode == 1 { find_h = 44.0; }
        if find_mode == 2 { find_h = 80.0; }
        let ed_h = hu - menu_h - tabs_h - status_h - find_h;
        let blocked = if dialog != 0 { ui::WINDOW_NO_INPUT } else { 0 };
        let bar_flags = ui::WINDOW_NO_SCROLLBAR | blocked;

        // メニュー
        var menu_action = 0;     // 1 新規 2 開く 3 保存 4 名前を付けて保存 5 閉じる 6 終わる 7 検索 8 置換 9 行へ 10 元に戻す 11 やり直し 12 すべて選択
        var enc_pick = -1;       // 保存の文字コード
        var eol_pick = -1;
        var reopen_pick = -1;    // この文字コードで開き直す
        if ui::begin(ctx, "menu", ui::rect(0.0, 0.0, wu, menu_h), bar_flags) {
            ui::menubar_begin(ctx);
            ui::layout_row_begin(ctx, ui::STATIC, 26.0, 4);
            ui::layout_row_push(ctx, 110.0);
            if ui::menu_begin_label(ctx, "ファイル", ui::TEXT_LEFT, float2 { 290.0, 230.0 }) {
                ui::layout_row_dynamic(ctx, 26.0, 1);
                if ui::menu_item_label(ctx, "新規  Ctrl+N", ui::TEXT_LEFT) { menu_action = 1; }
                if ui::menu_item_label(ctx, "開く...  Ctrl+O", ui::TEXT_LEFT) { menu_action = 2; }
                if ui::menu_item_label(ctx, "保存  Ctrl+S", ui::TEXT_LEFT) { menu_action = 3; }
                if ui::menu_item_label(ctx, "名前を付けて保存...", ui::TEXT_LEFT) { menu_action = 4; }
                if ui::menu_item_label(ctx, "タブを閉じる  Ctrl+W", ui::TEXT_LEFT) { menu_action = 5; }
                if ui::menu_item_label(ctx, "終わる  Ctrl+Q", ui::TEXT_LEFT) { menu_action = 6; }
                ui::menu_end(ctx);
            }
            ui::layout_row_push(ctx, 90.0);
            if ui::menu_begin_label(ctx, "編集", ui::TEXT_LEFT, float2 { 290.0, 230.0 }) {
                ui::layout_row_dynamic(ctx, 26.0, 1);
                if ui::menu_item_label(ctx, "元に戻す  Ctrl+Z", ui::TEXT_LEFT) { menu_action = 10; }
                if ui::menu_item_label(ctx, "やり直し  Ctrl+Y", ui::TEXT_LEFT) { menu_action = 11; }
                if ui::menu_item_label(ctx, "すべて選択  Ctrl+A", ui::TEXT_LEFT) { menu_action = 12; }
                if ui::menu_item_label(ctx, "検索...  Ctrl+F", ui::TEXT_LEFT) { menu_action = 7; }
                if ui::menu_item_label(ctx, "置換...  Ctrl+H", ui::TEXT_LEFT) { menu_action = 8; }
                if ui::menu_item_label(ctx, "行へ移動...  Ctrl+G", ui::TEXT_LEFT) { menu_action = 9; }
                ui::menu_end(ctx);
            }
            ui::layout_row_push(ctx, 90.0);
            if ui::menu_begin_label(ctx, "表示", ui::TEXT_LEFT, float2 { 220.0, 60.0 }) {
                ui::layout_row_dynamic(ctx, 26.0, 1);
                ui::checkbox_label(ctx, "折り返す", wrap);
                ui::menu_end(ctx);
            }
            ui::layout_row_push(ctx, 130.0);
            if ui::menu_begin_label(ctx, "文字コード", ui::TEXT_LEFT, float2 { 330.0, 560.0 }) {
                ui::layout_row_dynamic(ctx, 24.0, 1);
                ui::label(ctx, "保存する文字コード", ui::TEXT_LEFT);
                var e = 0;
                while e < ENC_COUNT {
                    var on = app.tabs[app.cur].enc == e;
                    if ui::selectable_label(ctx, enc_name(e), ui::TEXT_LEFT, on) { enc_pick = e; }
                    e++;
                }
                ui::label(ctx, "改行", ui::TEXT_LEFT);
                var k = 0;
                while k < 3 {
                    var on = app.tabs[app.cur].eol == k;
                    if ui::selectable_label(ctx, eol_name(k), ui::TEXT_LEFT, on) { eol_pick = k; }
                    k++;
                }
                ui::label(ctx, "この文字コードで開き直す", ui::TEXT_LEFT);
                e = 0;
                while e < 4 {
                    var off = false;
                    if ui::selectable_label(ctx, enc_name(e), ui::TEXT_LEFT, off) { reopen_pick = e; }
                    e++;
                }
                ui::menu_end(ctx);
            }
            ui::layout_row_end(ctx);
            ui::menubar_end(ctx);
        }
        ui::end(ctx);

        // タブ
        var tab_pick = -1;
        var tab_close = -1;
        var tab_add = false;
        if ui::begin(ctx, "tabs", ui::rect(0.0, menu_h, wu, tabs_h), bar_flags) {
            let n = app.tabs.len;
            var tw = (wu - 60.0) / (n as f32) - 30.0;
            if tw > 190.0 { tw = 190.0; }
            if tw < 80.0 { tw = 80.0; }
            ui::layout_row_begin(ctx, ui::STATIC, 26.0, n * 2 + 1);
            var i = 0;
            while i < n {
                var name: u8[>..] = [];
                tab_name(app, i, name);
                if app.tabs[i].dirty { name.append(" *"); }
                ui::layout_row_push(ctx, tw);
                var on = i == app.cur;
                if ui::selectable_label(ctx, name, ui::TEXT_LEFT, on) { tab_pick = i; }
                ui::layout_row_push(ctx, 26.0);
                if ui::button_label(ctx, "x") { tab_close = i; }
                i++;
            }
            ui::layout_row_push(ctx, 34.0);
            if ui::button_label(ctx, "+") { tab_add = true; }
            ui::layout_row_end(ctx);
        }
        ui::end(ctx);

        // 検索・置換
        var do_next = false;
        var do_prev = false;
        var do_repl = false;
        var do_repl_all = false;
        var find_close = false;
        if find_mode != 0 {
            if ui::begin(ctx, "find", ui::rect(0.0, hu - status_h - find_h, wu, find_h), bar_flags) {
                ui::layout_row(ctx, ui::DYNAMIC, 30.0, [0.08, 0.40, 0.12, 0.12, 0.28]);
                ui::label(ctx, "検索", ui::TEXT_LEFT);
                if focus_find { ui::edit_focus(ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER); focus_find = false; }
                let r = ui::edit_string(ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER, find_text, ui::FILTER_DEFAULT);
                if (r & ui::EDIT_COMMITTED) != 0 { do_next = true; }
                if ui::button_label(ctx, "次へ") { do_next = true; }
                if ui::button_label(ctx, "前へ") { do_prev = true; }
                ui::checkbox_label(ctx, "大小無視", find_ci);
                if find_mode == 2 {
                    ui::layout_row(ctx, ui::DYNAMIC, 30.0, [0.08, 0.40, 0.12, 0.12, 0.28]);
                    ui::label(ctx, "置換", ui::TEXT_LEFT);
                    ui::edit_string(ctx, ui::EDIT_FIELD, repl_text, ui::FILTER_DEFAULT);
                    if ui::button_label(ctx, "置換") { do_repl = true; }
                    if ui::button_label(ctx, "全部") { do_repl_all = true; }
                    if ui::button_label(ctx, "閉じる") { find_close = true; }
                } else {
                    // 検索だけのときは、閉じるを同じ行の右に
                }
            }
            ui::end(ctx);
        }

        // 編集
        var wflags = ui::EDIT_BOX;
        if wrap { wflags = wflags | ui::EDIT_NO_HORIZONTAL_SCROLL; }
        if ui::begin(ctx, "editor", ui::rect(0.0, menu_h + tabs_h, wu, ed_h), bar_flags) {
            let cr = ui::window_get_content_region_size(ctx);
            ui::layout_row_dynamic(ctx, cr.y - 2.0, 1);
            if dialog == 0 && !focus_find && !ui::wants_keyboard(ctx) { ui::edit_focus(ctx, wflags); }
            ui::edit_buffer(ctx, wflags, app.tabs[app.cur].ed, ui::FILTER_DEFAULT);
        }
        ui::end(ctx);

        // 状態の行
        if ui::begin(ctx, "status", ui::rect(0.0, hu - status_h, wu, status_h), ui::WINDOW_NO_SCROLLBAR) {
            ui::layout_row(ctx, ui::DYNAMIC, 22.0, [0.48, 0.14, 0.14, 0.12, 0.12]);
            if gfx::time() - app.msg_t < 6.0 { ui::label(ctx, app.msg, ui::TEXT_LEFT); }
            else {
                var p: u8[>..] = [];
                if app.tabs[app.cur].path.s.len > 0 { p.append(app.tabs[app.cur].path.s); } else { p.append("(まだ保存していません)"); }
                ui::label(ctx, p, ui::TEXT_LEFT);
            }
            var pos: u8[>..] = [];
            format(pos, app.line, " 行 ", app.col, " 列");
            ui::label(ctx, pos, ui::TEXT_LEFT);
            ui::label(ctx, enc_name(app.tabs[app.cur].enc), ui::TEXT_LEFT);
            ui::label(ctx, eol_name(app.tabs[app.cur].eol), ui::TEXT_LEFT);
            var cc: u8[>..] = [];
            format(cc, app.chars, " 文字");
            ui::label(ctx, cc, ui::TEXT_RIGHT);
        }
        ui::end(ctx);

        // ダイアログ
        var dlg_open: u8[>..] = [];       // 開くファイル
        var dlg_save: u8[>..] = [];       // 保存の先
        var dlg_cancel = false;
        var dlg_goto = -1;
        var dlg_close_save = false;
        var dlg_close_discard = false;
        if dialog != 0 {
            var dw: f32 = if wu - 40.0 < 620.0 { wu - 40.0 } else { 620.0 };
            var dh: f32 = if hu - 40.0 < 460.0 { hu - 40.0 } else { 460.0 };
            if dialog == 3 { dh = 120.0; dw = if dw < 400.0 { dw } else { 400.0 }; }
            if dialog == 4 { dh = 150.0; dw = if dw < 520.0 { dw } else { 520.0 }; }
            var title: u8[>..] = [];
            if dialog == 1 { title.append("開く"); }
            if dialog == 2 { title.append("名前を付けて保存"); }
            if dialog == 3 { title.append("行へ移動"); }
            if dialog == 4 { title.append("変更があります"); }
            if ui::begin_titled(ctx, "dialog", title, ui::rect((wu - dw) / 2.0, (hu - dh) / 2.0, dw, dh),
                                ui::WINDOW_BORDER | ui::WINDOW_TITLE | ui::WINDOW_NO_SCROLLBAR) {
                if dialog == 1 || dialog == 2 {
                    ui::layout_row_dynamic(ctx, 24.0, 1);
                    ui::label(ctx, cwd, ui::TEXT_LEFT);
                    ui::layout_row_dynamic(ctx, 28.0, 3);
                    if ui::button_label(ctx, "上のフォルダー") {
                        let up = dir_name(cwd);
                        var upc: u8[>..] = [];
                        upc.append(up);
                        cwd.clear();
                        cwd.append(upc);
                        scan_dir(cwd, entries);
                    }
                    if ui::button_label(ctx, "ホーム") {
                        cwd.clear();
                        if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
                        scan_dir(cwd, entries);
                    }
                    if ui::button_label(ctx, "キャンセル") { dlg_cancel = true; }
                    let list_h = dh - 24.0 - 28.0 - 28.0 - 28.0 - (if dialog == 2 { 70.0 } else { 40.0 });
                    ui::layout_row_dynamic(ctx, list_h, 1);
                    if ui::group_begin(ctx, "files", ui::WINDOW_BORDER) {
                        var i = 0;
                        while i < entries.len {
                            ui::layout_row_dynamic(ctx, 24.0, 1);
                            var label: u8[>..] = [];
                            label.append(entries[i].name);
                            if entries[i].dir { label.append("/"); }
                            var off = false;
                            if ui::selectable_label(ctx, label, ui::TEXT_LEFT, off) {
                                if entries[i].dir {
                                    var nd: u8[>..] = [];
                                    nd.append(cwd);
                                    if !(nd.len == 1 && nd[0] == '/') { nd.append("/"); }
                                    nd.append(entries[i].name);
                                    cwd.clear();
                                    cwd.append(nd);
                                    scan_dir(cwd, entries);
                                    break;
                                } else if dialog == 1 {
                                    dlg_open.append(cwd);
                                    if !(cwd.len == 1 && cwd[0] == '/') { dlg_open.append("/"); }
                                    dlg_open.append(entries[i].name);
                                } else {
                                    save_name.clear();
                                    save_name.append(entries[i].name);
                                }
                            }
                            i++;
                        }
                        ui::group_end(ctx);
                    }
                    if dialog == 2 {
                        ui::layout_row(ctx, ui::DYNAMIC, 30.0, [0.2, 0.55, 0.25]);
                        ui::label(ctx, "名前", ui::TEXT_LEFT);
                        let r = ui::edit_string(ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER, save_name, ui::FILTER_DEFAULT);
                        var go = ui::button_label(ctx, "保存");
                        if (r & ui::EDIT_COMMITTED) != 0 { go = true; }
                        if go && save_name.len > 0 {
                            dlg_save.append(cwd);
                            if !(cwd.len == 1 && cwd[0] == '/') { dlg_save.append("/"); }
                            dlg_save.append(save_name);
                        }
                    }
                } else if dialog == 3 {
                    ui::layout_row(ctx, ui::DYNAMIC, 30.0, [0.3, 0.7]);
                    ui::label(ctx, "行の番号", ui::TEXT_LEFT);
                    ui::edit_focus(ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER);
                    let r = ui::edit_string(ctx, ui::EDIT_FIELD | ui::EDIT_SIG_ENTER, goto_text, ui::FILTER_DECIMAL);
                    ui::layout_row_dynamic(ctx, 30.0, 2);
                    var go = ui::button_label(ctx, "移動");
                    if (r & ui::EDIT_COMMITTED) != 0 { go = true; }
                    if ui::button_label(ctx, "キャンセル") { dlg_cancel = true; }
                    if go {
                        let n, ok = parse_int(goto_text);
                        if ok { dlg_goto = n; }
                        dlg_cancel = true;
                    }
                } else if dialog == 4 {
                    ui::layout_row_dynamic(ctx, 34.0, 1);
                    ui::label(ctx, "保存していない変更があります。", ui::TEXT_LEFT);
                    ui::layout_row_dynamic(ctx, 34.0, 3);
                    if ui::button_label(ctx, "保存する") { dlg_close_save = true; }
                    if ui::button_label(ctx, "保存しない") { dlg_close_discard = true; }
                    if ui::button_label(ctx, "キャンセル") { dlg_cancel = true; }
                }
            }
            ui::end(ctx);
        }

        // ---- ui の結果を受ける
        if tab_pick >= 0 { app.cur = tab_pick; }
        if tab_add && app.tabs.len < MAX_TABS { new_tab(app); }
        if tab_close >= 0 && dialog == 0 {
            if app.tabs[tab_close].dirty { dialog = 4; close_idx = tab_close; }
            else { close_tab(app, tab_close); need_refresh = true; }
        }
        if enc_pick >= 0 { app.tabs[app.cur].enc = enc_pick; say(app, str("保存する文字コード: ", enc_name(enc_pick))); }
        if eol_pick >= 0 { app.tabs[app.cur].eol = eol_pick; say(app, str("改行: ", eol_name(eol_pick))); }
        if reopen_pick >= 0 {
            if app.tabs[app.cur].path.s.len == 0 { say(app, "保存したファイルだけ、開き直せます"); }
            else if app.tabs[app.cur].dirty { say(app, "変更があります。先に保存するか、閉じてください"); }
            else {
                var p: u8[>..] = [];
                p.append(app.tabs[app.cur].path.s);
                if load_into(app, app.cur, p, reopen_pick) { say(app, str(enc_name(reopen_pick), " で開き直しました")); }
                need_refresh = true;
            }
        }
        if menu_action == 1 { new_tab(app); }
        if menu_action == 2 {
            dialog = 1;
            cwd.clear();
            let cp = app.tabs[app.cur].path.s;
            if cp.len > 0 { cwd.append(dir_name(cp)); } else if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
            scan_dir(cwd, entries);
        }
        if menu_action == 3 || menu_action == 4 {
            if menu_action == 3 && app.tabs[app.cur].path.s.len > 0 { save_tab(app, app.cur, ""); need_refresh = true; }
            else {
                dialog = 2;
                cwd.clear();
                let cp = app.tabs[app.cur].path.s;
                if cp.len > 0 { cwd.append(dir_name(cp)); } else if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
                save_name.clear();
                if cp.len > 0 { save_name.append(base_name(cp)); } else { save_name.append("無題.txt"); }
                scan_dir(cwd, entries);
            }
        }
        if menu_action == 5 {
            if app.tabs[app.cur].dirty { dialog = 4; close_idx = app.cur; }
            else { close_tab(app, app.cur); need_refresh = true; }
        }
        if menu_action == 6 {
            var any = false;
            for t in app.tabs { if t.dirty { any = true; } }
            if any { dialog = 4; close_idx = -1; } else { quit = true; }
        }
        if menu_action == 7 { find_mode = 1; focus_find = true; }
        if menu_action == 8 { find_mode = 2; focus_find = true; }
        if menu_action == 9 { dialog = 3; goto_text.clear(); }
        if menu_action == 10 { ui::textedit_undo(app.tabs[app.cur].ed); need_refresh = true; }
        if menu_action == 11 { ui::textedit_redo(app.tabs[app.cur].ed); need_refresh = true; }
        if menu_action == 12 { ui::textedit_select_all(app.tabs[app.cur].ed); need_refresh = true; }

        if do_next { do_find(app, find_text, 1, find_ci); need_refresh = true; }
        if do_prev { do_find(app, find_text, -1, find_ci); need_refresh = true; }
        if do_repl {
            if replace_here(app, find_text, repl_text, find_ci) { do_find(app, find_text, 1, find_ci); }
            else { do_find(app, find_text, 1, find_ci); }
            need_refresh = true;
        }
        if do_repl_all { replace_all(app, find_text, repl_text, find_ci); need_refresh = true; }
        if find_close { find_mode = 0; }

        if dlg_cancel { dialog = 0; close_idx = -1; }
        if dlg_open.len > 0 { dialog = 0; open_file(app, dlg_open); need_refresh = true; }
        if dlg_save.len > 0 {
            dialog = 0;
            save_tab(app, app.cur, dlg_save);
            need_refresh = true;
        }
        if dlg_goto > 0 { goto_line(app, dlg_goto); need_refresh = true; }
        if dlg_close_discard {
            dialog = 0;
            if close_idx >= 0 { close_tab(app, close_idx); } else { quit = true; }
            close_idx = -1;
            need_refresh = true;
        }
        if dlg_close_save {
            dialog = 0;
            if close_idx >= 0 {
                if app.tabs[close_idx].path.s.len > 0 {
                    if save_tab(app, close_idx, "") { close_tab(app, close_idx); }
                } else {
                    app.cur = close_idx;
                    dialog = 2;
                    cwd.clear();
                    if !env("HOME", cwd) || cwd.len == 0 { cwd.append("/"); }
                    save_name.clear();
                    save_name.append("無題.txt");
                    scan_dir(cwd, entries);
                }
            } else {
                // 全部: 名前のあるものだけ保存して終わる。名前のないものは、そのまま回復用に取っておく(終わるときに書く)
                var i = 0;
                while i < app.tabs.len {
                    if app.tabs[i].dirty && app.tabs[i].path.s.len > 0 { save_tab(app, i, ""); }
                    i++;
                }
                quit = true;
            }
            close_idx = -1;
            need_refresh = true;
        }

        // ---- 後始末
        if need_refresh && app.cur >= 0 && app.cur < app.tabs.len { refresh(app); need_refresh = false; }
        if app.cur >= 0 && app.cur < app.tabs.len {
            var title2: u8[>..] = [];
            tab_name(app, app.cur, title2);
            if app.tabs[app.cur].dirty { title2.append(" *"); }
            title2.append(" - ");
            title2.append(TITLE);
            gfx::set_title(title2);
        }
        ui::render(ctx);
        drawn++;
        if quit || drawn == frames { break; }
    }
    save_recovery(app);
    if shot.len > 0 { gfx::screenshot(shot); }
}
