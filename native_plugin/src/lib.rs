// ============================================================================
// SF6 Match Filter & Big Opponent Card (Native REFramework Plugin - Rust DLL)
// Placed in: <Street Fighter 6>/reframework/plugins/sf6_match_filter.dll
//
// Features:
//   - Native REFramework C-ABI plugin: stays active during online matchmaking
//     (unaffected by REFramework's Lua online unload).
//   - Completely hidden during normal training / menus / battles.
//   - Auto-pops a crisp Chinese Win32 topmost Opponent Card (no focus steal!)
//     only during matchmaking confirmation (Phase 13..17, 38), auto-hides the
//     instant you accept or cancel.
//   - Shows Fighter, Controls (Classic/Modern), Network (Wired/Wi-Fi +
//     Direct/Relay + Platform), Rank/LP/MR, Win Streak, and Player Name/Code.
//   - Auto-declines Jamie (ID 3), Modern Controls, and custom banned fighters
//     or players; includes One-Click Ban buttons right on the popup card.
// ============================================================================

#![allow(non_camel_case_types, non_snake_case, dead_code)]

use std::collections::HashSet;
use std::ffi::{c_char, c_int, c_uint, c_void, CString};
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicI32, Ordering};
use std::sync::Mutex;
use std::thread;

// ============================================================================
// 1. Official REFramework C ABI bindings (1:1 with praydog/REFramework API.h)
// ============================================================================

type REFrameworkResult = c_int;
type REFrameworkTypeDefinitionHandle = *mut c_void;
type REFrameworkMethodHandle = *mut c_void;
type REFrameworkFieldHandle = *mut c_void;
type REFrameworkPropertyHandle = *mut c_void;
type REFrameworkManagedObjectHandle = *mut c_void;
type REFrameworkTDBHandle = *mut c_void;
type REFrameworkResourceManagerHandle = *mut c_void;
type REFrameworkVMContextHandle = *mut c_void;

type REFOnPreApplicationEntryCb = extern "C" fn();
type REFOnPostApplicationEntryCb = extern "C" fn();

#[repr(C)]
pub struct REFrameworkPluginVersion {
    pub major: c_int,
    pub minor: c_int,
    pub patch: c_int,
    pub game_name: *const c_char,
}

#[repr(C)]
pub struct REFrameworkPluginFunctions {
    pub on_lua_state_created: *const c_void,
    pub on_lua_state_destroyed: *const c_void,
    pub on_present: extern "C" fn(extern "C" fn()) -> bool,
    pub on_pre_application_entry: extern "C" fn(*const c_char, REFOnPreApplicationEntryCb) -> bool,
    pub on_post_application_entry: extern "C" fn(*const c_char, REFOnPostApplicationEntryCb) -> bool,
    pub lock_lua: *const c_void,
    pub unlock_lua: *const c_void,
    pub on_device_reset: *const c_void,
    pub on_message: *const c_void,
    pub log_error: *const c_void,
    pub log_warn: *const c_void,
    pub log_info: *const c_void,
    pub is_drawing_ui: extern "C" fn() -> bool,
    pub create_script_state: *const c_void,
    pub delete_script_state: *const c_void,
    pub on_imgui_frame: *const c_void,
    pub on_imgui_draw_ui: *const c_void,
    pub on_pre_gui_draw_element: *const c_void,
}

#[repr(C)]
pub struct REFrameworkTDBTypeDefinition {
    pub get_index: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_size: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_valuetype_size: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_fqn: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_name: extern "C" fn(REFrameworkTypeDefinitionHandle) -> *const c_char,
    pub get_namespace: extern "C" fn(REFrameworkTypeDefinitionHandle) -> *const c_char,
    pub get_full_name: extern "C" fn(REFrameworkTypeDefinitionHandle, *mut c_char, c_uint, *mut c_uint) -> REFrameworkResult,
    pub has_fieldptr_offset: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub get_fieldptr_offset: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_int,
    pub get_num_methods: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_num_fields: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub get_num_properties: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub is_derived_from: *const c_void,
    pub is_derived_from_by_name: *const c_void,
    pub is_valuetype: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub is_enum: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub is_by_ref: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub is_pointer: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub is_primitive: extern "C" fn(REFrameworkTypeDefinitionHandle) -> bool,
    pub get_vm_obj_type: extern "C" fn(REFrameworkTypeDefinitionHandle) -> c_uint,
    pub find_method: extern "C" fn(REFrameworkTypeDefinitionHandle, *const c_char) -> REFrameworkMethodHandle,
    pub find_field: extern "C" fn(REFrameworkTypeDefinitionHandle, *const c_char) -> REFrameworkFieldHandle,
    pub find_property: *const c_void,
    pub get_methods: extern "C" fn(REFrameworkTypeDefinitionHandle, *mut REFrameworkMethodHandle, c_uint, *mut c_uint) -> REFrameworkResult,
    pub get_fields: extern "C" fn(REFrameworkTypeDefinitionHandle, *mut REFrameworkFieldHandle, c_uint, *mut c_uint) -> REFrameworkResult,
    pub get_instance: *const c_void,
    pub create_instance_deprecated: *const c_void,
    pub create_instance: *const c_void,
    pub get_parent_type: extern "C" fn(REFrameworkTypeDefinitionHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_declaring_type: extern "C" fn(REFrameworkTypeDefinitionHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_underlying_type: extern "C" fn(REFrameworkTypeDefinitionHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_type_info: *const c_void,
    pub get_runtime_type: *const c_void,
}

#[repr(C, packed)]
pub struct InvokeRet {
    pub bytes: [u8; 128],
    pub exception_thrown: bool,
}

impl InvokeRet {
    fn zeroed() -> Self {
        Self { bytes: [0u8; 128], exception_thrown: false }
    }
    fn as_ptr(&self) -> *mut c_void {
        let mut arr = [0u8; 8];
        arr.copy_from_slice(&self.bytes[0..8]);
        usize::from_le_bytes(arr) as *mut c_void
    }
    fn as_i32(&self) -> i32 {
        let mut arr = [0u8; 4];
        arr.copy_from_slice(&self.bytes[0..4]);
        i32::from_le_bytes(arr)
    }
    fn as_bool(&self) -> bool {
        self.bytes[0] != 0
    }
}

#[repr(C)]
pub struct REFrameworkTDBMethod {
    pub invoke: extern "C" fn(REFrameworkMethodHandle, *mut c_void, *mut *mut c_void, c_uint, *mut c_void, c_uint) -> REFrameworkResult,
    pub get_function: extern "C" fn(REFrameworkMethodHandle) -> *mut c_void,
    pub get_name: extern "C" fn(REFrameworkMethodHandle) -> *const c_char,
    pub get_declaring_type: extern "C" fn(REFrameworkMethodHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_return_type: extern "C" fn(REFrameworkMethodHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_num_params: extern "C" fn(REFrameworkMethodHandle) -> c_uint,
}

#[repr(C)]
pub struct REFrameworkTDBField {
    pub get_name: extern "C" fn(REFrameworkFieldHandle) -> *const c_char,
    pub get_declaring_type: extern "C" fn(REFrameworkFieldHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_type: extern "C" fn(REFrameworkFieldHandle) -> REFrameworkTypeDefinitionHandle,
    pub get_offset_from_base: extern "C" fn(REFrameworkFieldHandle) -> c_uint,
    pub get_offset_from_fieldptr: extern "C" fn(REFrameworkFieldHandle) -> c_uint,
    pub get_flags: extern "C" fn(REFrameworkFieldHandle) -> c_uint,
    pub is_static: extern "C" fn(REFrameworkFieldHandle) -> bool,
    pub is_literal: extern "C" fn(REFrameworkFieldHandle) -> bool,
    pub get_init_data: extern "C" fn(REFrameworkFieldHandle) -> *mut c_void,
    pub get_data_raw: extern "C" fn(REFrameworkFieldHandle, *mut c_void, bool) -> *mut c_void,
    pub get_index: extern "C" fn(REFrameworkFieldHandle) -> c_uint,
}

#[repr(C)]
pub struct REFrameworkTDB {
    pub get_num_types: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_num_methods: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_num_fields: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_num_properties: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_strings_size: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_raw_data_size: extern "C" fn(REFrameworkTDBHandle) -> c_uint,
    pub get_string_database: extern "C" fn(REFrameworkTDBHandle) -> *const c_char,
    pub get_raw_database: extern "C" fn(REFrameworkTDBHandle) -> *mut u8,
    pub get_type: extern "C" fn(REFrameworkTDBHandle, c_uint) -> REFrameworkTypeDefinitionHandle,
    pub find_type: extern "C" fn(REFrameworkTDBHandle, *const c_char) -> REFrameworkTypeDefinitionHandle,
    pub find_type_by_fqn: extern "C" fn(REFrameworkTDBHandle, c_uint) -> REFrameworkTypeDefinitionHandle,
    pub get_method: extern "C" fn(REFrameworkTDBHandle, c_uint) -> REFrameworkMethodHandle,
    pub find_method: extern "C" fn(REFrameworkTDBHandle, *const c_char, *const c_char) -> REFrameworkMethodHandle,
    pub get_field: extern "C" fn(REFrameworkTDBHandle, c_uint) -> REFrameworkFieldHandle,
    pub find_field: extern "C" fn(REFrameworkTDBHandle, *const c_char, *const c_char) -> REFrameworkFieldHandle,
}

#[repr(C)]
pub struct REFrameworkManagedObject {
    pub add_ref: extern "C" fn(REFrameworkManagedObjectHandle),
    pub release: extern "C" fn(REFrameworkManagedObjectHandle),
    pub get_type_definition: extern "C" fn(REFrameworkManagedObjectHandle) -> REFrameworkTypeDefinitionHandle,
    pub is_managed_object: extern "C" fn(*mut c_void) -> bool,
}

#[repr(C)]
pub struct REFrameworkSDKFunctions {
    pub get_tdb: extern "C" fn() -> REFrameworkTDBHandle,
    pub get_resource_manager: extern "C" fn() -> REFrameworkResourceManagerHandle,
    pub get_vm_context: extern "C" fn() -> REFrameworkVMContextHandle,
    pub typeof_: extern "C" fn(*const c_char) -> REFrameworkManagedObjectHandle,
    pub get_managed_singleton: extern "C" fn(*const c_char) -> REFrameworkManagedObjectHandle,
    pub get_native_singleton: extern "C" fn(*const c_char) -> *mut c_void,
}

#[repr(C)]
pub struct REFrameworkSDKData {
    pub functions: *const REFrameworkSDKFunctions,
    pub tdb: *const REFrameworkTDB,
    pub type_definition: *const REFrameworkTDBTypeDefinition,
    pub method: *const REFrameworkTDBMethod,
    pub field: *const REFrameworkTDBField,
    pub property: *const c_void,
    pub managed_object: *const REFrameworkManagedObject,
}

#[repr(C)]
pub struct REFrameworkPluginInitializeParam {
    pub reframework_module: *mut c_void,
    pub version: *const REFrameworkPluginVersion,
    pub functions: *const REFrameworkPluginFunctions,
    pub renderer_data: *const c_void,
    pub sdk: *const REFrameworkSDKData,
}

// ============================================================================
// 2. Win32 Native GUI FFI
// ============================================================================

type HWND = *mut c_void;
type HINSTANCE = *mut c_void;
type HBRUSH = *mut c_void;
type HFONT = *mut c_void;
type HDC = *mut c_void;
type HMENU = *mut c_void;
type WPARAM = usize;
type LPARAM = isize;
type LRESULT = isize;

#[repr(C)]
struct RECT { left: i32, top: i32, right: i32, bottom: i32 }

#[repr(C)]
struct PAINTSTRUCT {
    hdc: HDC, fErase: i32, rcPaint: RECT, fRestore: i32, fIncUpdate: i32, rgbReserved: [u8; 32],
}

#[repr(C)]
struct POINT { x: i32, y: i32 }

#[repr(C)]
struct MSG { hwnd: HWND, message: u32, wParam: WPARAM, lParam: LPARAM, time: u32, pt: POINT, lPrivate: u32 }

type WNDPROC = extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT;

#[repr(C)]
struct WNDCLASSEXW {
    cbSize: u32, style: u32, lpfnWndProc: WNDPROC, cbClsExtra: i32, cbWndExtra: i32,
    hInstance: HINSTANCE, hIcon: *mut c_void, hCursor: *mut c_void, hbrBackground: HBRUSH,
    lpszMenuName: *const u16, lpszClassName: *const u16, hIconSm: *mut c_void,
}

#[link(name = "user32")]
extern "system" {
    fn RegisterClassExW(lpwcx: *const WNDCLASSEXW) -> u16;
    fn CreateWindowExW(
        dwExStyle: u32, lpClassName: *const u16, lpWindowName: *const u16, dwStyle: u32,
        x: i32, y: i32, nWidth: i32, nHeight: i32,
        hWndParent: HWND, hMenu: HMENU, hInstance: HINSTANCE, lpParam: *mut c_void,
    ) -> HWND;
    fn ShowWindow(hWnd: HWND, nCmdShow: i32) -> i32;
    fn InvalidateRect(hWnd: HWND, lpRect: *const RECT, bErase: i32) -> i32;
    fn UpdateWindow(hWnd: HWND) -> i32;
    fn GetMessageW(lpMsg: *mut MSG, hWnd: HWND, wMsgFilterMin: u32, wMsgFilterMax: u32) -> i32;
    fn TranslateMessage(lpMsg: *const MSG) -> i32;
    fn DispatchMessageW(lpMsg: *const MSG) -> LRESULT;
    fn DefWindowProcW(hWnd: HWND, Msg: u32, wParam: WPARAM, lParam: LPARAM) -> LRESULT;
    fn BeginPaint(hWnd: HWND, lpPaint: *mut PAINTSTRUCT) -> HDC;
    fn EndPaint(hWnd: HWND, lpPaint: *const PAINTSTRUCT) -> i32;
    fn FillRect(hDC: HDC, lprc: *const RECT, hbr: HBRUSH) -> i32;
    fn DrawTextW(hdc: HDC, lpchText: *const u16, cchText: i32, lprc: *mut RECT, format: u32) -> i32;
    fn GetSystemMetrics(nIndex: i32) -> i32;
    fn SetTimer(hWnd: HWND, nIDEvent: usize, uElapse: u32, lpTimerFunc: *const c_void) -> usize;
    fn LoadCursorW(hInstance: HINSTANCE, lpCursorName: *const u16) -> *mut c_void;
    fn SetLayeredWindowAttributes(hwnd: HWND, crKey: u32, bAlpha: u8, dwFlags: u32) -> i32;
    fn SetWindowRgn(hWnd: HWND, hRgn: *mut c_void, bRedraw: i32) -> i32;
    fn ReleaseCapture() -> i32;
    fn SendMessageW(hWnd: HWND, Msg: u32, wParam: WPARAM, lParam: LPARAM) -> LRESULT;
}

#[link(name = "gdi32")]
extern "system" {
    fn CreateSolidBrush(color: u32) -> HBRUSH;
    fn CreatePen(iStyle: i32, cWidth: i32, color: u32) -> *mut c_void;
    fn DeleteObject(ho: *mut c_void) -> i32;
    fn CreateFontW(
        cHeight: i32, cWidth: i32, cEscapement: i32, cOrientation: i32, cWeight: i32,
        bItalic: u32, bUnderline: u32, bStrikeOut: u32, iCharSet: u32,
        iOutPrecision: u32, iClipPrecision: u32, iQuality: u32, iPitchAndFamily: u32,
        pszFaceName: *const u16,
    ) -> HFONT;
    fn SelectObject(hdc: HDC, h: *mut c_void) -> *mut c_void;
    fn SetBkMode(hdc: HDC, mode: i32) -> i32;
    fn SetTextColor(hdc: HDC, color: u32) -> u32;
    fn RoundRect(hdc: HDC, left: i32, top: i32, right: i32, bottom: i32, width: i32, height: i32) -> i32;
    fn CreateRoundRectRgn(x1: i32, y1: i32, x2: i32, y2: i32, w: i32, h: i32) -> *mut c_void;
    fn CreateCompatibleDC(hdc: HDC) -> HDC;
    fn DeleteDC(hdc: HDC) -> i32;
    fn CreateCompatibleBitmap(hdc: HDC, cx: i32, cy: i32) -> *mut c_void;
    fn BitBlt(hdc: HDC, x: i32, y: i32, cx: i32, cy: i32, hdcSrc: HDC, x1: i32, y1: i32, rop: u32) -> i32;
}

#[link(name = "gdiplus")]
extern "system" {
    fn GdiplusStartup(token: *mut usize, input: *const GdiplusStartupInput, output: *mut c_void) -> i32;
    fn GdipCreateFromHDC(hdc: HDC, graphics: *mut *mut c_void) -> i32;
    fn GdipDeleteGraphics(graphics: *mut c_void) -> i32;
    fn GdipSetSmoothingMode(graphics: *mut c_void, mode: i32) -> i32;
    fn GdipSetInterpolationMode(graphics: *mut c_void, mode: i32) -> i32;
    fn GdipLoadImageFromFile(filename: *const u16, image: *mut *mut c_void) -> i32;
    fn GdipDisposeImage(image: *mut c_void) -> i32;
    fn GdipDrawImageRectI(graphics: *mut c_void, image: *mut c_void, x: i32, y: i32, w: i32, h: i32) -> i32;
    fn GdipCreateSolidFill(color: u32, brush: *mut *mut c_void) -> i32;
    fn GdipDeleteBrush(brush: *mut c_void) -> i32;
    fn GdipFillRectangleI(graphics: *mut c_void, brush: *mut c_void, x: i32, y: i32, w: i32, h: i32) -> i32;
    fn GdipCreatePen1(color: u32, width: f32, unit: i32, pen: *mut *mut c_void) -> i32;
    fn GdipDeletePen(pen: *mut c_void) -> i32;
    fn GdipDrawRectangleI(graphics: *mut c_void, pen: *mut c_void, x: i32, y: i32, w: i32, h: i32) -> i32;
}

#[repr(C)]
struct GdiplusStartupInput {
    gdiplus_version: u32,
    debug_event_callback: *const c_void,
    suppress_background_thread: i32,
    suppress_external_codecs: i32,
}

fn argb(a: u8, r: u8, g: u8, b: u8) -> u32 {
    ((a as u32) << 24) | ((r as u32) << 16) | ((g as u32) << 8) | (b as u32)
}

#[link(name = "kernel32")]
extern "system" {
    fn GetModuleHandleW(lpModuleName: *const u16) -> HINSTANCE;
}

const WS_POPUP: u32 = 0x80000000;
const WS_EX_TOPMOST: u32 = 0x00000008;
const WS_EX_TOOLWINDOW: u32 = 0x00000080;
const WS_EX_LAYERED: u32 = 0x00080000;
const WS_EX_NOACTIVATE: u32 = 0x08000000;
const LWA_ALPHA: u32 = 0x00000002;
const SW_HIDE: i32 = 0;
const SW_SHOWNOACTIVATE: i32 = 4;
const WM_PAINT: u32 = 0x000F;
const WM_ERASEBKGND: u32 = 0x0014;
const WM_NCLBUTTONDOWN: u32 = 0x00A1;
const WM_TIMER: u32 = 0x0113;
const WM_MOUSEMOVE: u32 = 0x0200;
const WM_LBUTTONDOWN: u32 = 0x0201;
const WM_MOUSEACTIVATE: u32 = 0x0021;
const HTCAPTION: WPARAM = 2;
const MA_NOACTIVATE: LRESULT = 3;
const TRANSPARENT: i32 = 1;
const PS_SOLID: i32 = 0;
const SRCCOPY: u32 = 0x00CC0020;
const DT_LEFT: u32 = 0x00000000;
const DT_CENTER: u32 = 0x00000001;
const DT_RIGHT: u32 = 0x00000002;
const DT_VCENTER: u32 = 0x00000004;
const DT_SINGLELINE: u32 = 0x00000020;

fn to_wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain(std::iter::once(0)).collect()
}

fn rgb(r: u8, g: u8, b: u8) -> u32 {
    (r as u32) | ((g as u32) << 8) | ((b as u32) << 16)
}

// ============================================================================
// 3. Global State, Fighter Names, Config & Logging
// ============================================================================

#[derive(Clone, Default, PartialEq)]
struct OpponentSnapshot {
    active: bool,
    phase: i32,
    fighter_id: i32,
    input_type: i32,
    interface_type: i32,
    platform_id: i32,
    is_relayed: bool,
    win_count: i32,
    lp_text: String,
    player_name: String,
    user_code: String,
    auto_declined: bool,
    decline_reason: String,
}

struct FilterConfig {
    enabled: bool,
    decline_modern: bool,
    decline_wifi: bool,
    decline_relay: bool,
    blocked_fighters: HashSet<i32>,
    blocked_players: HashSet<String>,
}

impl Default for FilterConfig {
    fn default() -> Self {
        let mut bf = HashSet::new();
        bf.insert(21); // Jamie (esf021) banned by default
        Self {
            enabled: true,
            decline_modern: true,
            decline_wifi: false,
            decline_relay: false,
            blocked_fighters: bf,
            blocked_players: HashSet::new(),
        }
    }
}

struct SharedState {
    snap: OpponentSnapshot,
    cfg: FilterConfig,
    dirty_ui: bool,
    request_decline_now: bool,
}

static mut G_SDK: *const REFrameworkSDKData = ptr::null();
static G_STATE: Mutex<Option<SharedState>> = Mutex::new(None);
static G_TICK: AtomicI32 = AtomicI32::new(0);
static G_DECLINED_THIS_MATCH: AtomicBool = AtomicBool::new(false);
static G_DECLINE_TICK: AtomicI32 = AtomicI32::new(0);
static G_LAST_PHASE: AtomicI32 = AtomicI32::new(-1);
static G_LAST_LOGGED_DIAG_PHASE: AtomicI32 = AtomicI32::new(-1);

// Verified against live SF6 v2.510.0 binary (5=Manon, 10=Ken, 21=Jamie)
fn fighter_cn_name(id: i32) -> &'static str {
    match id {
        1 => "隆 (Ryu)",
        2 => "卢克 (Luke)",
        3 => "金佰莉 (Kimberly)",
        4 => "春丽 (Chun-Li)",
        5 => "曼侬 (Manon)",
        6 => "桑吉尔夫 (Zangief)",
        7 => "JP",
        8 => "达尔西姆 (Dhalsim)",
        9 => "嘉米 (Cammy)",
        10 => "肯 (Ken)",
        11 => "迪·杰 (Dee Jay)",
        12 => "莉莉 (Lily)",
        13 => "阿鬼 (A.K.I.)",
        14 => "拉希德 (Rashid)",
        15 => "布兰卡 (Blanka)",
        16 => "蛛俐 (Juri)",
        17 => "玛丽莎 (Marisa)",
        18 => "古烈 (Guile)",
        19 => "艾德 (Ed)",
        20 => "本田 (E. Honda)",
        21 => "杰米 (Jamie)",
        22 => "豪鬼 (Akuma)",
        26 => "维加 (M. Bison)",
        27 => "特瑞 (Terry)",
        28 => "不知火舞 (Mai)",
        29 => "艾琳娜 (Elena)",
        30 => "沙加特 (Sagat)",
        31 => "深红毒蛇 (C. Viper)",
        32 => "阿历克斯 (Alex)",
        33 => "英格丽德 (Ingrid)",
        _ => "未知角色",
    }
}

fn input_cn_name(v: i32) -> &'static str {
    match v {
        0 => "经典模式 (Classic)",
        1 => "现代模式 (Modern)",
        2 => "动态模式 (Dynamic)",
        _ => "读取中...",
    }
}

fn interface_cn_name(v: i32) -> &'static str {
    match v {
        1 => "Wi-Fi 无线",
        2 => "有线网络 (Wired)",
        _ => "未知网络",
    }
}

fn platform_name(v: i32) -> &'static str {
    match v {
        1 => "PS4",
        2 => "PS5",
        3 => "XB1",
        4 => "Xbox Series",
        5 => "Steam",
        _ => "未知平台",
    }
}

fn data_dir() -> PathBuf {
    let mut p = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("."));
    p.pop();
    p.push("reframework");
    p.push("data");
    p.push("dodge_jamie");
    let _ = fs::create_dir_all(&p);
    p
}

fn log_line(msg: &str) {
    let mut p = data_dir();
    p.push("native_plugin.log");
    if let Ok(mut f) = OpenOptions::new().create(true).append(true).open(p) {
        let _ = writeln!(f, "{}", msg);
    }
}

fn save_config_file(cfg: &FilterConfig) {
    let mut p = data_dir();
    p.push("plugin_config.ini");
    let mut fighters: Vec<i32> = cfg.blocked_fighters.iter().copied().collect();
    fighters.sort();
    let f_str: Vec<String> = fighters.iter().map(|x| x.to_string()).collect();
    let p_str: Vec<String> = cfg.blocked_players.iter().cloned().collect();
    let body = format!(
        "enabled={}\ndecline_modern={}\ndecline_wifi={}\ndecline_relay={}\nblocked_fighters={}\nblocked_players={}\n",
        cfg.enabled, cfg.decline_modern, cfg.decline_wifi, cfg.decline_relay,
        f_str.join(","), p_str.join(",")
    );
    let _ = fs::write(p, body);
}

fn load_config_file() -> FilterConfig {
    let mut cfg = FilterConfig::default();
    let mut p = data_dir();
    p.push("plugin_config.ini");
    if let Ok(text) = fs::read_to_string(p) {
        for line in text.lines() {
            if let Some((k, v)) = line.split_once('=') {
                let k = k.trim();
                let v = v.trim();
                match k {
                    "enabled" => cfg.enabled = v == "true",
                    "decline_modern" => cfg.decline_modern = v == "true",
                    "decline_wifi" => cfg.decline_wifi = v == "true",
                    "decline_relay" => cfg.decline_relay = v == "true",
                    "blocked_fighters" => {
                        cfg.blocked_fighters.clear();
                        for part in v.split(',') {
                            if let Ok(id) = part.trim().parse::<i32>() {
                                cfg.blocked_fighters.insert(id);
                            }
                        }
                    }
                    "blocked_players" => {
                        cfg.blocked_players.clear();
                        for part in v.split(',') {
                            let s = part.trim().to_lowercase();
                            if !s.is_empty() {
                                cfg.blocked_players.insert(s);
                            }
                        }
                    }
                    _ => {}
                }
            }
        }
    } else {
        save_config_file(&cfg);
    }
    cfg
}

// ============================================================================
// 4. REFramework SDK Helpers (ValueType + Class Safe)
// ============================================================================

unsafe fn get_singleton(name: &str) -> REFrameworkManagedObjectHandle {
    if G_SDK.is_null() { return ptr::null_mut(); }
    let c = CString::new(name).unwrap();
    ((*(*G_SDK).functions).get_managed_singleton)(c.as_ptr())
}

unsafe fn get_obj_td(obj: REFrameworkManagedObjectHandle) -> REFrameworkTypeDefinitionHandle {
    if obj.is_null() || G_SDK.is_null() { return ptr::null_mut(); }
    if !((*(*G_SDK).managed_object).is_managed_object)(obj) { return ptr::null_mut(); }
    ((*(*G_SDK).managed_object).get_type_definition)(obj)
}

unsafe fn find_field(td: REFrameworkTypeDefinitionHandle, name: &str) -> REFrameworkFieldHandle {
    if td.is_null() || G_SDK.is_null() { return ptr::null_mut(); }
    let c = CString::new(name).unwrap();
    ((*(*G_SDK).type_definition).find_field)(td, c.as_ptr())
}

unsafe fn find_method(td: REFrameworkTypeDefinitionHandle, name: &str) -> REFrameworkMethodHandle {
    if td.is_null() || G_SDK.is_null() { return ptr::null_mut(); }
    let c = CString::new(name).unwrap();
    ((*(*G_SDK).type_definition).find_method)(td, c.as_ptr())
}

// Reads a nested field whether it is a ValueType (struct inline) or Class (reference ptr)
unsafe fn read_field_obj_td(
    obj: *mut c_void,
    td: REFrameworkTypeDefinitionHandle,
    is_vt: bool,
    field_name: &str,
) -> (*mut c_void, REFrameworkTypeDefinitionHandle, bool) {
    if obj.is_null() || td.is_null() {
        return (ptr::null_mut(), ptr::null_mut(), false);
    }
    let f = find_field(td, field_name);
    if f.is_null() {
        return (ptr::null_mut(), ptr::null_mut(), false);
    }
    let ftd = ((*(*G_SDK).field).get_type)(f);
    let f_is_vt = !ftd.is_null() && ((*(*G_SDK).type_definition).is_valuetype)(ftd);
    let raw = ((*(*G_SDK).field).get_data_raw)(f, obj, is_vt);
    if raw.is_null() {
        return (ptr::null_mut(), ftd, f_is_vt);
    }
    if f_is_vt {
        (raw, ftd, true)
    } else {
        (*(raw as *const *mut c_void), ftd, false)
    }
}

unsafe fn read_field_i8_td(obj: *mut c_void, td: REFrameworkTypeDefinitionHandle, is_vt: bool, field_name: &str, default: i32) -> i32 {
    if obj.is_null() || td.is_null() { return default; }
    let f = find_field(td, field_name);
    if f.is_null() { return default; }
    let raw = ((*(*G_SDK).field).get_data_raw)(f, obj, is_vt);
    if raw.is_null() { return default; }
    *(raw as *const i8) as i32
}

unsafe fn read_field_i32_td(obj: *mut c_void, td: REFrameworkTypeDefinitionHandle, is_vt: bool, field_name: &str, default: i32) -> i32 {
    if obj.is_null() || td.is_null() { return default; }
    let f = find_field(td, field_name);
    if f.is_null() { return default; }
    let raw = ((*(*G_SDK).field).get_data_raw)(f, obj, is_vt);
    if raw.is_null() { return default; }
    *(raw as *const i32)
}

unsafe fn read_field_u32_td(obj: *mut c_void, td: REFrameworkTypeDefinitionHandle, is_vt: bool, field_name: &str, default: u32) -> u32 {
    if obj.is_null() || td.is_null() { return default; }
    let f = find_field(td, field_name);
    if f.is_null() { return default; }
    let raw = ((*(*G_SDK).field).get_data_raw)(f, obj, is_vt);
    if raw.is_null() { return default; }
    *(raw as *const u32)
}

unsafe fn read_field_ptr_td(obj: *mut c_void, td: REFrameworkTypeDefinitionHandle, is_vt: bool, field_name: &str) -> *mut c_void {
    if obj.is_null() || td.is_null() { return ptr::null_mut(); }
    let f = find_field(td, field_name);
    if f.is_null() { return ptr::null_mut(); }
    let raw = ((*(*G_SDK).field).get_data_raw)(f, obj, is_vt);
    if raw.is_null() { return ptr::null_mut(); }
    *(raw as *const *mut c_void)
}

unsafe fn read_field_ptr(obj: REFrameworkManagedObjectHandle, field_name: &str) -> *mut c_void {
    let td = get_obj_td(obj);
    read_field_ptr_td(obj, td, false, field_name)
}

unsafe fn read_field_i32(obj: REFrameworkManagedObjectHandle, field_name: &str, default: i32) -> i32 {
    let td = get_obj_td(obj);
    read_field_i32_td(obj, td, false, field_name, default)
}

unsafe fn read_system_string(str_obj: REFrameworkManagedObjectHandle) -> String {
    if str_obj.is_null() || G_SDK.is_null() { return String::new(); }
    if !((*(*G_SDK).managed_object).is_managed_object)(str_obj) { return String::new(); }
    let len = *((str_obj as *const u8).add(0x10) as *const i32);
    if len <= 0 || len > 128 { return String::new(); }
    let chars_ptr = (str_obj as *const u8).add(0x14) as *const u16;
    let slice = std::slice::from_raw_parts(chars_ptr, len as usize);
    String::from_utf16_lossy(slice)
}

unsafe fn invoke0(obj: REFrameworkManagedObjectHandle, method_name: &str) -> Option<InvokeRet> {
    let td = get_obj_td(obj);
    if td.is_null() { return None; }
    let m = find_method(td, method_name);
    if m.is_null() { return None; }
    let mut ret = InvokeRet::zeroed();
    let res = ((*(*G_SDK).method).invoke)(
        m, obj, ptr::null_mut(), 0,
        &mut ret as *mut InvokeRet as *mut c_void,
        std::mem::size_of::<InvokeRet>() as c_uint,
    );
    if res == 0 && !ret.exception_thrown { Some(ret) } else { None }
}

unsafe fn invoke1_bool(obj: REFrameworkManagedObjectHandle, method_name: &str, val: bool) -> bool {
    let td = get_obj_td(obj);
    if td.is_null() { return false; }
    let m = find_method(td, method_name);
    if m.is_null() { return false; }
    let mut arg: *mut c_void = (if val { 1usize } else { 0usize }) as *mut c_void;
    let mut ret = InvokeRet::zeroed();
    let res = ((*(*G_SDK).method).invoke)(
        m, obj, &mut arg as *mut *mut c_void, std::mem::size_of::<*mut c_void>() as c_uint,
        &mut ret as *mut InvokeRet as *mut c_void,
        std::mem::size_of::<InvokeRet>() as c_uint,
    );
    res == 0 && !ret.exception_thrown
}

unsafe fn invoke1_i32(obj: REFrameworkManagedObjectHandle, method_name: &str, val: i32) -> Option<InvokeRet> {
    let td = get_obj_td(obj);
    if td.is_null() { return None; }
    let m = find_method(td, method_name);
    if m.is_null() { return None; }
    let mut arg: *mut c_void = (val as isize as usize) as *mut c_void;
    let mut ret = InvokeRet::zeroed();
    let res = ((*(*G_SDK).method).invoke)(
        m, obj, &mut arg as *mut *mut c_void, std::mem::size_of::<*mut c_void>() as c_uint,
        &mut ret as *mut InvokeRet as *mut c_void,
        std::mem::size_of::<InvokeRet>() as c_uint,
    );
    if res == 0 && !ret.exception_thrown { Some(ret) } else { None }
}

unsafe fn parse_league_point(lp_obj: *mut c_void, lp_td: REFrameworkTypeDefinitionHandle, lp_vt: bool) -> String {
    if lp_obj.is_null() { return "N/A".to_string(); }
    let td = if lp_vt { lp_td } else { get_obj_td(lp_obj) };
    if td.is_null() { return "N/A".to_string(); }
    let mut fields = [ptr::null_mut::<c_void>(); 32];
    let mut count: c_uint = 0;
    let res = ((*(*G_SDK).type_definition).get_fields)(
        td, fields.as_mut_ptr(),
        (fields.len() * std::mem::size_of::<REFrameworkFieldHandle>()) as c_uint,
        &mut count,
    );
    if res != 0 || count == 0 { return "N/A".to_string(); }

    let mut lp_val: Option<i32> = None;
    let mut mr_val: Option<i32> = None;
    let mut fallback: Vec<String> = Vec::new();

    for i in 0..(count as usize).min(fields.len()) {
        let f = fields[i];
        if f.is_null() || ((*(*G_SDK).field).is_static)(f) { continue; }
        let name_ptr = ((*(*G_SDK).field).get_name)(f);
        if name_ptr.is_null() { continue; }
        let fname = std::ffi::CStr::from_ptr(name_ptr).to_string_lossy().to_lowercase();
        let raw = ((*(*G_SDK).field).get_data_raw)(f, lp_obj, lp_vt);
        if raw.is_null() { continue; }
        let v = *(raw as *const i32);
        if fname.contains("master") || fname == "mr" || fname.contains("rate") {
            if v > 0 { mr_val = Some(v); }
        } else if fname.contains("point") || fname == "lp" {
            if v >= 0 { lp_val = Some(v); }
        } else if v > 0 && v < 10_000_000 && fallback.len() < 2 {
            fallback.push(format!("{}={}", fname, v));
        }
    }

    match (lp_val, mr_val) {
        (Some(lp), Some(mr)) => format!("{} LP / {} MR", lp, mr),
        (Some(lp), None) => format!("{} LP", lp),
        (None, Some(mr)) => format!("{} MR", mr),
        (None, None) => {
            if !fallback.is_empty() { fallback.join(", ") } else { "未定级 / 0 LP".to_string() }
        }
    }
}

struct MemberData {
    fid: i32,
    sfid: i32,
    effective_fid: i32,
    input_type: i32,
    iface: i32,
    plat: i32,
    wc: i32,
    lp_text: String,
    pname: String,
    ucode: String,
    s_vt: bool,
    p_vt: bool,
}

unsafe fn read_member_fields(member: REFrameworkManagedObjectHandle) -> MemberData {
    let mut out = MemberData {
        fid: -1, sfid: -1, effective_fid: -1, input_type: -1, iface: 0, plat: 0, wc: 0,
        lp_text: "读取中...".to_string(), pname: String::new(), ucode: String::new(),
        s_vt: false, p_vt: false,
    };
    let m_td = get_obj_td(member);
    if m_td.is_null() { return out; }

    let (setting, s_td, s_vt) = read_field_obj_td(member, m_td, false, "BattleSetting");
    let (profile, p_td, p_vt) = read_field_obj_td(member, m_td, false, "BattleProfile");
    out.s_vt = s_vt;
    out.p_vt = p_vt;

    if !setting.is_null() {
        let std_use = if s_vt { s_td } else { get_obj_td(setting) };
        out.fid = read_field_i32_td(setting, std_use, s_vt, "FighterId", -1);
        out.sfid = read_field_i32_td(setting, std_use, s_vt, "SelectedFighterId", -1);
        // Prefer SelectedFighterId when FighterId is unset/default (1=Ryu) and SelectedFighterId is a valid fighter (not 254 random)
        out.effective_fid = if out.sfid > 0 && out.sfid != 254 && (out.fid <= 1 || out.sfid != out.fid) {
            out.sfid
        } else {
            out.fid
        };
        // EConfigInputType is a 1-byte enum (i8), adjacent to IsNegativeEdge:bool!
        // Reading i32 previously grabbed IsNegativeEdge in the upper byte (e.g. 0x0101 = 257).
        out.input_type = read_field_i8_td(setting, std_use, s_vt, "InputType", -1);
    }

    if !profile.is_null() {
        let ptd_use = if p_vt { p_td } else { get_obj_td(profile) };
        let fid_str = read_field_ptr_td(profile, ptd_use, p_vt, "FId");
        out.pname = read_system_string(fid_str);
        if out.pname.is_empty() {
            let acc_str = read_field_ptr_td(profile, ptd_use, p_vt, "AccountId");
            out.pname = read_system_string(acc_str);
        }
        let sid = read_field_u32_td(profile, ptd_use, p_vt, "ShortId", 0);
        if sid > 0 { out.ucode = sid.to_string(); }
        out.iface = read_field_i32_td(profile, ptd_use, p_vt, "InterfaceType", 0);
        out.plat = read_field_i32_td(profile, ptd_use, p_vt, "PlatformId", 0);
        out.wc = read_field_i32_td(profile, ptd_use, p_vt, "WinCount", 0);
        let (lp_obj, lp_td, lp_vt) = read_field_obj_td(profile, ptd_use, p_vt, "LeaguePoint");
        if !lp_obj.is_null() {
            out.lp_text = parse_league_point(lp_obj, lp_td, lp_vt);
        }
    }
    out
}

unsafe fn execute_decline(mm: REFrameworkManagedObjectHandle, reason: &str) {
    let mut via = "none";
    let ui_ctrl = read_field_ptr(mm, "UIMatchingCtrl");
    if !ui_ctrl.is_null() {
        if let Some(sel_ret) = invoke0(ui_ctrl, "get_MatchingSelect") {
            let sel = sel_ret.as_ptr();
            if !sel.is_null() {
                let ok1 = invoke1_bool(sel, "set_IsApply", false);
                let ok2 = invoke1_bool(sel, "set_IsDecide", true);
                if ok1 && ok2 { via = "UIWidget_MatchingSelect"; }
            }
        }
    }
    if via == "none" {
        if invoke0(mm, "MatchEstablishCancel").is_some() {
            via = "MatchEstablishCancel";
        }
    }
    G_DECLINED_THIS_MATCH.store(true, Ordering::Relaxed);
    G_DECLINE_TICK.store(G_TICK.load(Ordering::Relaxed), Ordering::Relaxed);
    log_line(&format!("AUTO-DECLINE fired | reason={} | via={}", reason, via));
}

// ============================================================================
// 5. Game Logic Thread Callback (UpdateBehavior)
// ============================================================================

extern "C" fn on_update_behavior() {
    let tick = G_TICK.fetch_add(1, Ordering::Relaxed) + 1;
    if tick % 4 != 0 { return; }

    unsafe {
        let mm = get_singleton("app.MatchingManager");
        if mm.is_null() { return; }

        let phase = read_field_i32(mm, "Phase", 0);
        let prev_phase = G_LAST_PHASE.swap(phase, Ordering::Relaxed);
        if phase != prev_phase {
            log_line(&format!("PHASE {} -> {}", prev_phase, phase));
        }

        // Only show card during active matchmaking confirmation (13..17, 38); auto-hide at 19 (entering battle)
        let match_active = (phase >= 13 && phase <= 17) || phase == 38;
        if !match_active {
            if phase == 0 || phase == 9 || phase == 30 {
                G_DECLINED_THIS_MATCH.store(false, Ordering::Relaxed);
                G_LAST_LOGGED_DIAG_PHASE.store(-1, Ordering::Relaxed);
            }
            if let Ok(mut guard) = G_STATE.lock() {
                if let Some(st) = guard.as_mut() {
                    if st.snap.active {
                        st.snap.active = false;
                        st.dirty_ui = true;
                    }
                    st.request_decline_now = false;
                }
            }
            return;
        }

        let nm = get_singleton("app.network.NetworkManager");
        let mut snap = OpponentSnapshot {
            active: true,
            phase,
            fighter_id: -1,
            input_type: -1,
            interface_type: 0,
            platform_id: 0,
            is_relayed: false,
            win_count: 0,
            lp_text: "读取中...".to_string(),
            player_name: String::new(),
            user_code: String::new(),
            auto_declined: G_DECLINED_THIS_MATCH.load(Ordering::Relaxed),
            decline_reason: String::new(),
        };

        if !nm.is_null() {
            if let Some(sess_ret) = invoke0(nm, "get_Session") {
                let sess = sess_ret.as_ptr();
                if let Some(fg_ret) = invoke0(sess, "get_FGBattle") {
                    let fg = fg_ret.as_ptr();
                    if !fg.is_null() {
                        if let Some(rel_ret) = invoke0(fg, "IsRelayedByServer") {
                            snap.is_relayed = rel_ret.as_bool();
                        }

                        let self_info = invoke0(fg, "get_SelfBattleMemberInfo")
                            .map(|r| r.as_ptr())
                            .unwrap_or(ptr::null_mut());
                        let self_idx = if !self_info.is_null() {
                            read_field_i32(self_info, "MemberIndex", -999)
                        } else { -999 };

                        let mut enemy = invoke0(fg, "GetEnemyMemberInfo")
                            .map(|r| r.as_ptr())
                            .unwrap_or(ptr::null_mut());

                        let list = read_field_ptr(fg, "BattleMemberInfoList");

                        // One-time full diagnostic dump at Phase 16 (FG_Confirm)
                        if phase == 16 && G_LAST_LOGGED_DIAG_PHASE.load(Ordering::Relaxed) != 16 {
                            G_LAST_LOGGED_DIAG_PHASE.store(16, Ordering::Relaxed);
                            let cnt = if !list.is_null() { invoke0(list, "get_Count").map(|r| r.as_i32()).unwrap_or(0) } else { 0 };
                            log_line(&format!("DIAG phase=16 self_idx={} self_ptr={:?} enemy_ptr={:?} list_cnt={}", self_idx, self_info, enemy, cnt));
                            if !list.is_null() {
                                for i in 0..cnt.min(4) {
                                    if let Some(item_ret) = invoke1_i32(list, "get_Item", i) {
                                        let item = item_ret.as_ptr();
                                        let idx = read_field_i32(item, "MemberIndex", -1);
                                        let join = invoke0(item, "get_IsJoin").map(|r| r.as_bool()).unwrap_or(false);
                                        let d = read_member_fields(item);
                                        log_line(&format!(
                                            "  list[{}] idx={} join={} svt={} pvt={} fid={} sfid={} eff={} inp={} net={} plat={} wc={} lp='{}' name='{}' code='{}'",
                                            i, idx, join, d.s_vt, d.p_vt, d.fid, d.sfid, d.effective_fid,
                                            d.input_type, d.iface, d.plat, d.wc, d.lp_text, d.pname, d.ucode
                                        ));
                                    }
                                }
                            }
                            let bdesc = read_field_ptr(mm, "<BattleDesc>k__BackingField");
                            if !bdesc.is_null() {
                                for p in 0..2 {
                                    if let Some(fd_ret) = invoke1_i32(bdesc, "getPlayerFighterDesc", p) {
                                        let fd = fd_ret.as_ptr();
                                        if !fd.is_null() {
                                            let dfid = read_field_i32(fd, "FighterId", -1);
                                            let dcmd = read_field_i32(fd, "CommandType", -1);
                                            log_line(&format!("  BattleDesc[{}] FighterId={} CommandType={}", p, dfid, dcmd));
                                        }
                                    }
                                }
                            }
                        }

                        // Prefer non-self joined member in BattleMemberInfoList
                        if !list.is_null() {
                            let cnt = invoke0(list, "get_Count").map(|r| r.as_i32()).unwrap_or(0);
                            for i in 0..cnt.min(4) {
                                if let Some(item_ret) = invoke1_i32(list, "get_Item", i) {
                                    let item = item_ret.as_ptr();
                                    if !item.is_null() && item != self_info {
                                        let idx = read_field_i32(item, "MemberIndex", -1);
                                        let join = invoke0(item, "get_IsJoin").map(|r| r.as_bool()).unwrap_or(false);
                                        if idx != self_idx && join {
                                            enemy = item;
                                            break;
                                        }
                                    }
                                }
                            }
                        }

                        if !enemy.is_null() {
                            let d = read_member_fields(enemy);
                            snap.fighter_id = d.effective_fid;
                            snap.input_type = d.input_type;
                            snap.interface_type = d.iface;
                            snap.platform_id = d.plat;
                            snap.win_count = d.wc;
                            snap.lp_text = d.lp_text;
                            snap.player_name = d.pname;
                            snap.user_code = d.ucode;
                        }
                    }
                }
            }
        }

        // Evaluate auto-decline on confirm popup (FG_Confirm=16 or AR_Confirm=38)
        let mut do_decline_reason: Option<String> = None;
        if let Ok(mut guard) = G_STATE.lock() {
            if let Some(st) = guard.as_mut() {
                if st.request_decline_now && (phase == 16 || phase == 38) {
                    st.request_decline_now = false;
                    do_decline_reason = Some("一键拉黑触发拒绝".to_string());
                } else if st.cfg.enabled && (phase == 16 || phase == 38) && snap.fighter_id > 0 {
                    if st.cfg.blocked_fighters.contains(&snap.fighter_id) {
                        do_decline_reason = Some(format!("黑名单角色: {}", fighter_cn_name(snap.fighter_id)));
                    } else if st.cfg.decline_modern && snap.input_type == 1 {
                        do_decline_reason = Some("自动拒绝现代模式".to_string());
                    } else if st.cfg.decline_wifi && snap.interface_type == 1 {
                        do_decline_reason = Some("自动拒绝 Wi-Fi".to_string());
                    } else if st.cfg.decline_relay && snap.is_relayed {
                        do_decline_reason = Some("自动拒绝中继连接".to_string());
                    } else if (!snap.user_code.is_empty() && st.cfg.blocked_players.contains(&snap.user_code.to_lowercase()))
                        || (!snap.player_name.is_empty() && st.cfg.blocked_players.contains(&snap.player_name.to_lowercase()))
                    {
                        do_decline_reason = Some("黑名单玩家".to_string());
                    }
                }

                if let Some(ref r) = do_decline_reason {
                    snap.auto_declined = true;
                    snap.decline_reason = r.clone();
                }

                if st.snap != snap {
                    st.snap = snap;
                    st.dirty_ui = true;
                }
            }
        }

        if let Some(reason) = do_decline_reason {
            if !G_DECLINED_THIS_MATCH.load(Ordering::Relaxed) {
                execute_decline(mm, &reason);
            } else if tick - G_DECLINE_TICK.load(Ordering::Relaxed) == 28 {
                let _ = invoke0(mm, "MatchEstablishCancel");
                log_line("Fallback MatchEstablishCancel fired");
            }
        }
    }
}

// ============================================================================
// 6. Native Win32 + GDI+ Wallpaper & Fighter Portrait Opponent Card (Zero-Flicker)
// ============================================================================

const CARD_W: i32 = 780;
const CARD_H: i32 = 366;

const HEADER_RECT: RECT = RECT { left: 0, top: 0, right: CARD_W, bottom: 50 };
const BTN_BAN_FIGHTER: RECT = RECT { left: 226, top: 292, right: 400, bottom: 332 };
const BTN_BAN_PLAYER: RECT = RECT { left: 412, top: 292, right: 582, bottom: 332 };
const BTN_TOGGLE_MODERN: RECT = RECT { left: 594, top: 292, right: 762, bottom: 332 };
const WATERMARK_RECT: RECT = RECT { left: 710, top: 337, right: 764, bottom: 361 };

static G_HOVER_BTN: AtomicI32 = AtomicI32::new(0);
static mut G_BG_IMAGE: *mut c_void = ptr::null_mut();
static mut G_AVATAR_IMAGE: *mut c_void = ptr::null_mut();
static mut G_PORTRAIT_IMAGE: *mut c_void = ptr::null_mut();
static mut G_PORTRAIT_FIGHTER_ID: i32 = -1;

fn pt_in_rect(x: i32, y: i32, r: &RECT) -> bool {
    x >= r.left && x <= r.right && y >= r.top && y <= r.bottom
}

unsafe fn gdip_fill_rect(gp: *mut c_void, x: i32, y: i32, w: i32, h: i32, color: u32) {
    let mut br: *mut c_void = ptr::null_mut();
    if GdipCreateSolidFill(color, &mut br) == 0 && !br.is_null() {
        GdipFillRectangleI(gp, br, x, y, w, h);
        GdipDeleteBrush(br);
    }
}

unsafe fn gdip_draw_rect(gp: *mut c_void, x: i32, y: i32, w: i32, h: i32, color: u32, width: f32) {
    let mut pen: *mut c_void = ptr::null_mut();
    if GdipCreatePen1(color, width, 2, &mut pen) == 0 && !pen.is_null() {
        GdipDrawRectangleI(gp, pen, x, y, w, h);
        GdipDeletePen(pen);
    }
}

unsafe fn ensure_bg_loaded() {
    if G_BG_IMAGE.is_null() {
        let mut p = data_dir();
        p.push("bg.png");
        if p.exists() {
            let w = to_wide(&p.to_string_lossy());
            let mut img: *mut c_void = ptr::null_mut();
            if GdipLoadImageFromFile(w.as_ptr(), &mut img) == 0 && !img.is_null() {
                G_BG_IMAGE = img;
            }
        }
    }
    if G_AVATAR_IMAGE.is_null() {
        let mut p = data_dir();
        p.push("avatar.png");
        if p.exists() {
            let w = to_wide(&p.to_string_lossy());
            let mut img: *mut c_void = ptr::null_mut();
            if GdipLoadImageFromFile(w.as_ptr(), &mut img) == 0 && !img.is_null() {
                G_AVATAR_IMAGE = img;
            }
        }
    }
}

unsafe fn ensure_portrait_loaded(fighter_id: i32) {
    if fighter_id == G_PORTRAIT_FIGHTER_ID { return; }
    if !G_PORTRAIT_IMAGE.is_null() {
        GdipDisposeImage(G_PORTRAIT_IMAGE);
        G_PORTRAIT_IMAGE = ptr::null_mut();
    }
    G_PORTRAIT_FIGHTER_ID = fighter_id;
    if fighter_id <= 0 { return; }

    let mut p = data_dir();
    p.push("portraits_v2");
    p.push(format!("{}.png", fighter_id));
    if p.exists() {
        let w = to_wide(&p.to_string_lossy());
        let mut img: *mut c_void = ptr::null_mut();
        if GdipLoadImageFromFile(w.as_ptr(), &mut img) == 0 && !img.is_null() {
            G_PORTRAIT_IMAGE = img;
        }
    }
}

unsafe fn draw_text_rect(hdc: HDC, font: HFONT, r: &RECT, color: u32, flags: u32, text: &str) {
    let old_f = SelectObject(hdc, font);
    SetTextColor(hdc, color);
    let mut tr = RECT { left: r.left, top: r.top, right: r.right, bottom: r.bottom };
    let ws = to_wide(text);
    DrawTextW(hdc, ws.as_ptr(), -1, &mut tr, flags);
    SelectObject(hdc, old_f);
}

unsafe fn draw_glass_tile(
    hdc: HDC,
    gp: *mut c_void,
    f_label: HFONT,
    f_value: HFONT,
    r: &RECT,
    accent: u32,
    label: &str,
    value: &str,
    val_col: u32,
) {
    let w = r.right - r.left;
    let h = r.bottom - r.top;
    gdip_fill_rect(gp, r.left, r.top, w, h, argb(202, 20, 14, 34));
    gdip_draw_rect(gp, r.left, r.top, w, h, argb(150, 235, 145, 200), 1.0);
    // Left neon accent stripe
    gdip_fill_rect(gp, r.left + 7, r.top + 11, 4, h - 22, accent);

    let r_lbl = RECT { left: r.left + 19, top: r.top + 7, right: r.right - 8, bottom: r.top + 27 };
    let r_val = RECT { left: r.left + 19, top: r.top + 29, right: r.right - 8, bottom: r.bottom - 7 };
    draw_text_rect(hdc, f_label, &r_lbl, rgb(215, 195, 225), DT_LEFT | DT_VCENTER | DT_SINGLELINE, label);
    draw_text_rect(hdc, f_value, &r_val, val_col, DT_LEFT | DT_VCENTER | DT_SINGLELINE, value);
}

unsafe fn draw_glass_button(hdc: HDC, gp: *mut c_void, font: HFONT, r: &RECT, bg: u32, border: u32, text: &str) {
    gdip_fill_rect(gp, r.left, r.top, r.right - r.left, r.bottom - r.top, bg);
    gdip_draw_rect(gp, r.left, r.top, r.right - r.left, r.bottom - r.top, border, 1.2);
    draw_text_rect(hdc, font, r, rgb(255, 255, 255), DT_CENTER | DT_VCENTER | DT_SINGLELINE, text);
}

extern "system" fn card_wnd_proc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    unsafe {
        match msg {
            WM_MOUSEACTIVATE => MA_NOACTIVATE,
            WM_ERASEBKGND => 1,
            WM_TIMER => {
                let mut should_show = false;
                let mut dirty = false;
                if let Ok(mut guard) = G_STATE.lock() {
                    if let Some(st) = guard.as_mut() {
                        should_show = st.snap.active;
                        dirty = st.dirty_ui;
                        st.dirty_ui = false;
                    }
                }
                static mut WAS_VISIBLE: bool = false;
                if should_show && !WAS_VISIBLE {
                    WAS_VISIBLE = true;
                    ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                    InvalidateRect(hwnd, ptr::null(), 0);
                    UpdateWindow(hwnd);
                } else if !should_show && WAS_VISIBLE {
                    WAS_VISIBLE = false;
                    G_HOVER_BTN.store(0, Ordering::Relaxed);
                    ShowWindow(hwnd, SW_HIDE);
                } else if should_show && dirty {
                    InvalidateRect(hwnd, ptr::null(), 0);
                }
                0
            }
            WM_MOUSEMOVE => {
                let x = (lparam & 0xFFFF) as i16 as i32;
                let y = ((lparam >> 16) & 0xFFFF) as i16 as i32;
                let h = if pt_in_rect(x, y, &BTN_BAN_FIGHTER) {
                    1
                } else if pt_in_rect(x, y, &BTN_BAN_PLAYER) {
                    2
                } else if pt_in_rect(x, y, &BTN_TOGGLE_MODERN) {
                    3
                } else {
                    0
                };
                if G_HOVER_BTN.swap(h, Ordering::Relaxed) != h {
                    InvalidateRect(hwnd, ptr::null(), 0);
                }
                0
            }
            WM_LBUTTONDOWN => {
                let x = (lparam & 0xFFFF) as i16 as i32;
                let y = ((lparam >> 16) & 0xFFFF) as i16 as i32;
                if pt_in_rect(x, y, &HEADER_RECT) {
                    ReleaseCapture();
                    SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
                    return 0;
                }
                if let Ok(mut guard) = G_STATE.lock() {
                    if let Some(st) = guard.as_mut() {
                        if pt_in_rect(x, y, &BTN_BAN_FIGHTER) && st.snap.fighter_id > 0 {
                            let fid = st.snap.fighter_id;
                            if st.cfg.blocked_fighters.contains(&fid) {
                                st.cfg.blocked_fighters.remove(&fid);
                                log_line(&format!("UI: Unbanned fighter {}", fid));
                            } else {
                                st.cfg.blocked_fighters.insert(fid);
                                st.request_decline_now = true;
                                log_line(&format!("UI: One-click banned fighter {}", fid));
                            }
                            save_config_file(&st.cfg);
                            st.dirty_ui = true;
                        } else if pt_in_rect(x, y, &BTN_BAN_PLAYER) {
                            let key = if !st.snap.user_code.is_empty() {
                                st.snap.user_code.to_lowercase()
                            } else {
                                st.snap.player_name.to_lowercase()
                            };
                            if !key.is_empty() {
                                st.cfg.blocked_players.insert(key.clone());
                                st.request_decline_now = true;
                                save_config_file(&st.cfg);
                                log_line(&format!("UI: One-click banned player {}", key));
                                st.dirty_ui = true;
                            }
                        } else if pt_in_rect(x, y, &BTN_TOGGLE_MODERN) {
                            st.cfg.decline_modern = !st.cfg.decline_modern;
                            save_config_file(&st.cfg);
                            log_line(&format!("UI: Toggle decline_modern={}", st.cfg.decline_modern));
                            st.dirty_ui = true;
                        }
                    }
                }
                InvalidateRect(hwnd, ptr::null(), 0);
                0
            }
            WM_PAINT => {
                let mut ps: PAINTSTRUCT = std::mem::zeroed();
                let screen_dc = BeginPaint(hwnd, &mut ps);

                // Double-buffered offscreen DC (100% zero flicker)
                let hdc = CreateCompatibleDC(screen_dc);
                let bmp = CreateCompatibleBitmap(screen_dc, CARD_W, CARD_H);
                let old_bmp = SelectObject(hdc, bmp);
                SetBkMode(hdc, TRANSPARENT);

                let (snap, is_f_banned, modern_on) = {
                    let guard = G_STATE.lock().unwrap();
                    if let Some(st) = guard.as_ref() {
                        (
                            st.snap.clone(),
                            st.cfg.blocked_fighters.contains(&st.snap.fighter_id),
                            st.cfg.decline_modern,
                        )
                    } else {
                        (OpponentSnapshot::default(), false, true)
                    }
                };

                ensure_bg_loaded();
                ensure_portrait_loaded(snap.fighter_id);

                let mut gp: *mut c_void = ptr::null_mut();
                GdipCreateFromHDC(hdc, &mut gp);
                if !gp.is_null() {
                    GdipSetSmoothingMode(gp, 4); // SmoothingModeAntiAlias
                    GdipSetInterpolationMode(gp, 7); // InterpolationModeHighQualityBicubic

                    // 1. User Sakura Kuroneko wallpaper background (or dark fallback)
                    if !G_BG_IMAGE.is_null() {
                        GdipDrawImageRectI(gp, G_BG_IMAGE, 0, 0, CARD_W, CARD_H);
                        // Soft dark translucent veil so text pops crisply while sakura & Kuroneko shine through
                        gdip_fill_rect(gp, 0, 0, CARD_W, CARD_H, argb(128, 16, 10, 26));
                    } else {
                        gdip_fill_rect(gp, 0, 0, CARD_W, CARD_H, argb(255, 17, 14, 28));
                    }

                    // 2. Frosted dark-violet header bar
                    gdip_fill_rect(gp, 0, 0, CARD_W, 50, argb(205, 28, 16, 48));
                    gdip_fill_rect(gp, 0, 50, CARD_W, 2, argb(220, 240, 145, 200));

                    // 3. Left Fighter Portrait Glass Frame (200x268)
                    let port_x = 16;
                    let port_y = 64;
                    let port_w = 196;
                    let port_h = 270;
                    gdip_fill_rect(gp, port_x, port_y, port_w, port_h, argb(195, 18, 12, 30));
                    if !G_PORTRAIT_IMAGE.is_null() {
                        GdipDrawImageRectI(gp, G_PORTRAIT_IMAGE, port_x + 2, port_y + 2, port_w - 4, port_h - 38);
                    }
                    // Bottom name plate inside portrait frame
                    gdip_fill_rect(gp, port_x + 1, port_y + port_h - 36, port_w - 2, 35, argb(220, 24, 14, 40));
                    let port_border = if is_f_banned {
                        argb(240, 255, 85, 105)
                    } else {
                        argb(220, 245, 155, 205)
                    };
                    gdip_draw_rect(gp, port_x, port_y, port_w, port_h, port_border, 2.0);
                }

                let font_name = to_wide("Microsoft YaHei UI");
                let f_title = CreateFontW(-20, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_badge = CreateFontW(-14, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_label = CreateFontW(-13, 0, 0, 0, 500, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_value = CreateFontW(-19, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_player = CreateFontW(-15, 0, 0, 0, 600, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_btn = CreateFontW(-14, 0, 0, 0, 700, 0, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());
                let f_wm = CreateFontW(-13, 0, 0, 0, 500, 1, 0, 0, 1, 0, 0, 5, 0, font_name.as_ptr());

                // Header Title & Status Badge
                let r_title = RECT { left: 20, top: 6, right: 520, bottom: 44 };
                draw_text_rect(hdc, f_title, &r_title, rgb(255, 242, 250), DT_LEFT | DT_VCENTER | DT_SINGLELINE, "SF6 对局战前情报卡");

                let badge_r = RECT { left: 586, top: 10, right: CARD_W - 18, bottom: 40 };
                if !gp.is_null() {
                    if snap.auto_declined {
                        gdip_fill_rect(gp, badge_r.left, badge_r.top, badge_r.right - badge_r.left, badge_r.bottom - badge_r.top, argb(230, 195, 38, 62));
                        gdip_draw_rect(gp, badge_r.left, badge_r.top, badge_r.right - badge_r.left, badge_r.bottom - badge_r.top, argb(255, 255, 130, 150), 1.0);
                    } else {
                        gdip_fill_rect(gp, badge_r.left, badge_r.top, badge_r.right - badge_r.left, badge_r.bottom - badge_r.top, argb(225, 28, 128, 82));
                        gdip_draw_rect(gp, badge_r.left, badge_r.top, badge_r.right - badge_r.left, badge_r.bottom - badge_r.top, argb(255, 110, 240, 175), 1.0);
                    }
                }
                draw_text_rect(
                    hdc, f_badge, &badge_r, rgb(255, 255, 255),
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                    if snap.auto_declined { "正在自动拒绝" } else { "已匹配到对手" },
                );

                // Portrait Name Plate Text
                let r_pname = RECT { left: 18, top: 298, right: 210, bottom: 332 };
                let pname_short = if snap.fighter_id > 0 { fighter_cn_name(snap.fighter_id) } else { "等待对手..." };
                draw_text_rect(
                    hdc, f_player, &r_pname,
                    if is_f_banned { rgb(255, 110, 120) } else { rgb(255, 232, 245) },
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE, pname_short,
                );

                // Right 2x2 Frosted Info Tiles
                let tile1 = RECT { left: 226, top: 64, right: 488, bottom: 136 };
                let tile2 = RECT { left: 500, top: 64, right: 762, bottom: 136 };
                let tile3 = RECT { left: 226, top: 148, right: 488, bottom: 220 };
                let tile4 = RECT { left: 500, top: 148, right: 762, bottom: 220 };

                if !gp.is_null() {
                    let f_val = if snap.fighter_id > 0 {
                        format!("{}{}", fighter_cn_name(snap.fighter_id), if is_f_banned { " [黑名单]" } else { "" })
                    } else {
                        "读取中...".to_string()
                    };
                    draw_glass_tile(
                        hdc, gp, f_label, f_value, &tile1,
                        if is_f_banned { argb(255, 255, 85, 100) } else { argb(255, 255, 155, 205) },
                        "对手角色", &f_val,
                        if is_f_banned { rgb(255, 110, 120) } else { rgb(255, 215, 238) },
                    );

                    let is_modern = snap.input_type == 1;
                    let c_val = format!("{}{}", input_cn_name(snap.input_type), if is_modern && modern_on { " [拒]" } else { "" });
                    draw_glass_tile(
                        hdc, gp, f_label, f_value, &tile2,
                        if is_modern { argb(255, 255, 85, 100) } else { argb(255, 105, 235, 175) },
                        "操作模式", &c_val,
                        if is_modern { rgb(255, 110, 120) } else { rgb(140, 255, 195) },
                    );

                    let net_val = format!(
                        "{} | {}",
                        interface_cn_name(snap.interface_type),
                        if snap.is_relayed { "中继" } else { "直连" }
                    );
                    let net_warn = snap.interface_type == 1 || snap.is_relayed;
                    draw_glass_tile(
                        hdc, gp, f_label, f_value, &tile3,
                        if net_warn { argb(255, 255, 195, 75) } else { argb(255, 95, 215, 255) },
                        &format!("网络状态 ({})", platform_name(snap.platform_id)), &net_val,
                        if net_warn { rgb(255, 220, 110) } else { rgb(150, 235, 255) },
                    );

                    let lp_val = if snap.win_count > 1 {
                        format!("{} ({}连胜)", snap.lp_text, snap.win_count)
                    } else {
                        snap.lp_text.clone()
                    };
                    draw_glass_tile(
                        hdc, gp, f_label, f_value, &tile4,
                        argb(255, 255, 215, 95),
                        "段位分 / LP", &lp_val,
                        rgb(255, 235, 135),
                    );

                    // Player Info Bar
                    let p_bar = RECT { left: 226, top: 234, right: 762, bottom: 278 };
                    gdip_fill_rect(gp, p_bar.left, p_bar.top, p_bar.right - p_bar.left, p_bar.bottom - p_bar.top, argb(205, 20, 14, 34));
                    gdip_draw_rect(gp, p_bar.left, p_bar.top, p_bar.right - p_bar.left, p_bar.bottom - p_bar.top, argb(140, 225, 145, 200), 1.0);

                    let p_left = RECT { left: 240, top: 234, right: 575, bottom: 278 };
                    let p_right = RECT { left: 575, top: 234, right: 750, bottom: 278 };
                    let p_txt = if !snap.player_name.is_empty() {
                        format!("玩家昵称：{}", snap.player_name)
                    } else {
                        "玩家昵称：等待档案包...".to_string()
                    };
                    draw_text_rect(hdc, f_player, &p_left, rgb(245, 235, 250), DT_LEFT | DT_VCENTER | DT_SINGLELINE, &p_txt);
                    let code_txt = if !snap.user_code.is_empty() {
                        format!("ID: {}", snap.user_code)
                    } else {
                        "拖动顶部栏移动".to_string()
                    };
                    draw_text_rect(hdc, f_label, &p_right, rgb(200, 180, 215), DT_RIGHT | DT_VCENTER | DT_SINGLELINE, &code_txt);

                    // Bottom Action Buttons
                    let hov = G_HOVER_BTN.load(Ordering::Relaxed);
                    let btn1_txt = if is_f_banned { "取消 Ban 该角色" } else { "一键 Ban 该角色" };
                    let btn1_bg = if is_f_banned {
                        if hov == 1 { argb(235, 52, 145, 90) } else { argb(220, 36, 112, 68) }
                    } else {
                        if hov == 1 { argb(235, 212, 58, 78) } else { argb(220, 175, 42, 62) }
                    };
                    draw_glass_button(hdc, gp, f_btn, &BTN_BAN_FIGHTER, btn1_bg, argb(240, 255, 155, 185), btn1_txt);

                    let btn2_bg = if hov == 2 { argb(235, 158, 65, 175) } else { argb(220, 122, 48, 140) };
                    draw_glass_button(hdc, gp, f_btn, &BTN_BAN_PLAYER, btn2_bg, argb(240, 235, 155, 255), "一键拉黑该玩家");

                    let btn3_txt = if modern_on { "自动拒现代：开" } else { "自动拒现代：关" };
                    let btn3_bg = if modern_on {
                        if hov == 3 { argb(235, 52, 138, 205) } else { argb(220, 38, 108, 165) }
                    } else {
                        if hov == 3 { argb(235, 98, 92, 118) } else { argb(220, 68, 64, 84) }
                    };
                    draw_glass_button(hdc, gp, f_btn, &BTN_TOGGLE_MODERN, btn3_bg, argb(240, 150, 220, 255), btn3_txt);

                    // Subtle corner watermark with circular Ruri Gokou (Kuroneko) avatar
                    if !G_AVATAR_IMAGE.is_null() {
                        GdipDrawImageRectI(gp, G_AVATAR_IMAGE, 686, 338, 22, 22);
                    }
                    draw_text_rect(hdc, f_wm, &WATERMARK_RECT, rgb(235, 200, 235), DT_RIGHT | DT_VCENTER | DT_SINGLELINE, "by 黑猫");

                    // Outer sakura-pink neon border
                    gdip_draw_rect(gp, 1, 1, CARD_W - 2, CARD_H - 2, argb(240, 240, 145, 205), 2.5);
                    GdipDeleteGraphics(gp);
                }

                BitBlt(screen_dc, 0, 0, CARD_W, CARD_H, hdc, 0, 0, SRCCOPY);

                DeleteObject(f_title);
                DeleteObject(f_badge);
                DeleteObject(f_label);
                DeleteObject(f_value);
                DeleteObject(f_player);
                DeleteObject(f_btn);
                DeleteObject(f_wm);
                SelectObject(hdc, old_bmp);
                DeleteObject(bmp);
                DeleteDC(hdc);
                EndPaint(hwnd, &ps);
                0
            }
            _ => DefWindowProcW(hwnd, msg, wparam, lparam),
        }
    }
}

fn spawn_card_ui_thread() {
    thread::spawn(|| unsafe {
        let mut gdip_token: usize = 0;
        let gdip_in = GdiplusStartupInput {
            gdiplus_version: 1,
            debug_event_callback: ptr::null(),
            suppress_background_thread: 0,
            suppress_external_codecs: 0,
        };
        GdiplusStartup(&mut gdip_token, &gdip_in, ptr::null_mut());

        let hinst = GetModuleHandleW(ptr::null());
        let cls_name = to_wide("SF6OpponentCardOverlayClass");
        let wnd_name = to_wide("SF6 Opponent Card");
        let wc = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            style: 0x0003,
            lpfnWndProc: card_wnd_proc,
            cbClsExtra: 0,
            cbWndExtra: 0,
            hInstance: hinst,
            hIcon: ptr::null_mut(),
            hCursor: LoadCursorW(ptr::null_mut(), 32512 as *const u16),
            hbrBackground: ptr::null_mut(),
            lpszMenuName: ptr::null(),
            lpszClassName: cls_name.as_ptr(),
            hIconSm: ptr::null_mut(),
        };
        RegisterClassExW(&wc);

        let screen_w = GetSystemMetrics(0);
        let x = ((screen_w - CARD_W) / 2).max(40);
        let y = 52;

        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_NOACTIVATE,
            cls_name.as_ptr(),
            wnd_name.as_ptr(),
            WS_POPUP,
            x, y, CARD_W, CARD_H,
            ptr::null_mut(), ptr::null_mut(), hinst, ptr::null_mut(),
        );
        if hwnd.is_null() {
            log_line("ERROR: CreateWindowExW failed");
            return;
        }
        let rgn = CreateRoundRectRgn(0, 0, CARD_W + 1, CARD_H + 1, 18, 18);
        SetWindowRgn(hwnd, rgn, 0);
        SetLayeredWindowAttributes(hwnd, 0, 246, LWA_ALPHA);
        SetTimer(hwnd, 1, 50, ptr::null());
        log_line("Native Win32 + GDI+ Wallpaper & Portrait Opponent Card created");

        let mut msg: MSG = std::mem::zeroed();
        while GetMessageW(&mut msg, ptr::null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    });
}

// ============================================================================
// 7. REFramework Native Plugin Entry Points
// ============================================================================

#[no_mangle]
pub extern "C" fn reframework_plugin_required_version(version: *mut REFrameworkPluginVersion) {
    unsafe {
        if !version.is_null() {
            (*version).major = 1;
            (*version).minor = 4;
            (*version).patch = 0;
            (*version).game_name = b"SF6\0".as_ptr() as *const c_char;
        }
    }
}

#[no_mangle]
pub extern "C" fn reframework_plugin_initialize(param: *const REFrameworkPluginInitializeParam) -> bool {
    unsafe {
        if param.is_null() || (*param).sdk.is_null() || (*param).functions.is_null() {
            return false;
        }
        G_SDK = (*param).sdk;

        let cfg = load_config_file();
        if let Ok(mut guard) = G_STATE.lock() {
            *guard = Some(SharedState {
                snap: OpponentSnapshot::default(),
                cfg,
                dirty_ui: false,
                request_decline_now: false,
            });
        }

        log_line("=== SF6 Match Filter Native DLL Plugin Initialized (Audited Build) ===");
        spawn_card_ui_thread();

        let entry = CString::new("UpdateBehavior").unwrap();
        let ok = ((*(*param).functions).on_pre_application_entry)(entry.as_ptr(), on_update_behavior);
        log_line(&format!("Registered UpdateBehavior callback: {}", ok));
        true
    }
}
