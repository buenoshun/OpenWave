# OpenWave GUI v1.0
# Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

$ErrorActionPreference = "Stop"

New-Item -ItemType Directory -Force -Path "openwave\.cargo", "openwave\src" | Out-Null

if (Test-Path "ow_tr2.ico") {
    Copy-Item "ow_tr2.ico" "openwave\ow_tr2.ico" -Force
    Write-Host "Copied ow_tr2.ico into openwave\ow_tr2.ico" -ForegroundColor Green
} elseif (Test-Path "..\ow_tr2.ico") {
    Copy-Item "..\ow_tr2.ico" "openwave\ow_tr2.ico" -Force
    Write-Host "Copied ..\ow_tr2.ico into openwave\ow_tr2.ico" -ForegroundColor Green
} elseif (Test-Path "openwave\ow_tr2.ico") {
    Write-Host "Keeping existing openwave\ow_tr2.ico" -ForegroundColor Green
} else {
    Write-Host "Warning: ow_tr2.ico not found; building without custom exe icon." -ForegroundColor Yellow
}

@'
# OpenWave GUI v1.0
# Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

[target.x86_64-pc-windows-msvc]
rustflags = ["-C", "target-feature=+crt-static"]
'@ | Set-Content -Encoding UTF8 "openwave\.cargo\config.toml"

@'
# OpenWave GUI v1.0
# Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

[package]
name = "openwave"
version = "0.23.0"
edition = "2021"

[dependencies]
eframe = "0.29"
egui = "0.29"
egui_plot = "0.29"
rfd = "0.15"
regex = "1.11"
crossbeam-channel = "0.5"
serde = { version = "1.0", features = ["derive"] }
serde_json = "1.0"
portable-pty = "0.8"
libloading = "0.8"

[build-dependencies]
winresource = "0.1"

[profile.release]
opt-level = 3
lto = true
codegen-units = 1
strip = true
'@ | Set-Content -Encoding UTF8 "openwave\Cargo.toml"

@'
// OpenWave GUI v1.0
// Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

fn main() {
    println!("cargo:rerun-if-changed=ow_tr2.ico");
    if std::env::var_os("CARGO_CFG_WINDOWS").is_some()
        && std::path::Path::new("ow_tr2.ico").exists()
    {
        let mut res = winresource::WindowsResource::new();
        res.set_icon("ow_tr2.ico");
        res.compile().expect("Failed to compile Windows icon resource");
    }
}
'@ | Set-Content -Encoding UTF8 "openwave\build.rs"

@'
// OpenWave GUI v1.0
// Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

use libloading::Library;
use std::ffi::c_void;
use std::path::PathBuf;
use std::thread;
use std::time::{Duration, Instant};

type FtHandle = *mut c_void;
type FnCreateDeviceInfoList = unsafe extern "system" fn(*mut u32) -> u32;
type FnOpen = unsafe extern "system" fn(i32, *mut FtHandle) -> u32;
type FnGetDeviceInfo =
    unsafe extern "system" fn(FtHandle, *mut u32, *mut u32, *mut u8, *mut u8, *mut c_void) -> u32;
type FnClose = unsafe extern "system" fn(FtHandle) -> u32;
type FnResetDevice = unsafe extern "system" fn(FtHandle) -> u32;
type FnPurge = unsafe extern "system" fn(FtHandle, u32) -> u32;
type FnSetLatencyTimer = unsafe extern "system" fn(FtHandle, u8) -> u32;
type FnSetTimeouts = unsafe extern "system" fn(FtHandle, u32, u32) -> u32;
type FnGetQueueStatus = unsafe extern "system" fn(FtHandle, *mut u32) -> u32;
type FnWrite = unsafe extern "system" fn(FtHandle, *const u8, u32, *mut u32) -> u32;
type FnRead = unsafe extern "system" fn(FtHandle, *mut u8, u32, *mut u32) -> u32;

const BASE_BITS: u8 = 0x2C;
const BIT_TCK: u8 = 0x01;
const BIT_TMS: u8 = 0x02;
const BIT_TDI: u8 = 0x10;
const BIT_READ: u8 = 0x40;
const BIT_SHMODE: u8 = 0x80;

struct FtApi {
    create_list: FnCreateDeviceInfoList,
    open: FnOpen,
    get_device_info: FnGetDeviceInfo,
    close: FnClose,
    reset_device: FnResetDevice,
    purge: FnPurge,
    set_latency_timer: FnSetLatencyTimer,
    set_timeouts: FnSetTimeouts,
    get_queue_status: FnGetQueueStatus,
    write: FnWrite,
    read: FnRead,
}

pub struct NativeBlaster {
    handle: FtHandle,
    api: FtApi,
    _lib: Library,
    pub description: String,
}

unsafe impl Send for NativeBlaster {}

impl Drop for NativeBlaster {
    fn drop(&mut self) {
        if !self.handle.is_null() {
            let off: [u8; 1] = [0x00];
            let mut written: u32 = 0;
            unsafe {
                let _ = (self.api.write)(self.handle, off.as_ptr(), 1, &mut written);
                let _ = (self.api.close)(self.handle);
            }
            self.handle = std::ptr::null_mut();
        }
    }
}

fn load_ftd2xx_library() -> Result<Library, String> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("ftd2xx64.dll"));
            candidates.push(dir.join("ftd2xx.dll"));
        }
    }
    candidates.push(PathBuf::from(r"C:\Windows\System32\ftd2xx.dll"));
    candidates.push(PathBuf::from("ftd2xx64.dll"));
    candidates.push(PathBuf::from("ftd2xx.dll"));

    let mut last_err = String::new();
    for path in candidates {
        match unsafe { Library::new(&path) } {
            Ok(lib) => return Ok(lib),
            Err(e) => last_err = format!("{}: {e}", path.display()),
        }
    }
    Err(format!(
        "Could not load 64-bit ftd2xx.dll (last error: {last_err})"
    ))
}

impl NativeBlaster {
    pub fn open() -> Result<Self, String> {
        let lib = load_ftd2xx_library()?;
        let api = unsafe {
            FtApi {
                create_list: *lib
                    .get::<FnCreateDeviceInfoList>(b"FT_CreateDeviceInfoList")
                    .map_err(|e| format!("FT_CreateDeviceInfoList: {e}"))?,
                open: *lib
                    .get::<FnOpen>(b"FT_Open")
                    .map_err(|e| format!("FT_Open: {e}"))?,
                get_device_info: *lib
                    .get::<FnGetDeviceInfo>(b"FT_GetDeviceInfo")
                    .map_err(|e| format!("FT_GetDeviceInfo: {e}"))?,
                close: *lib
                    .get::<FnClose>(b"FT_Close")
                    .map_err(|e| format!("FT_Close: {e}"))?,
                reset_device: *lib
                    .get::<FnResetDevice>(b"FT_ResetDevice")
                    .map_err(|e| format!("FT_ResetDevice: {e}"))?,
                purge: *lib
                    .get::<FnPurge>(b"FT_Purge")
                    .map_err(|e| format!("FT_Purge: {e}"))?,
                set_latency_timer: *lib
                    .get::<FnSetLatencyTimer>(b"FT_SetLatencyTimer")
                    .map_err(|e| format!("FT_SetLatencyTimer: {e}"))?,
                set_timeouts: *lib
                    .get::<FnSetTimeouts>(b"FT_SetTimeouts")
                    .map_err(|e| format!("FT_SetTimeouts: {e}"))?,
                get_queue_status: *lib
                    .get::<FnGetQueueStatus>(b"FT_GetQueueStatus")
                    .map_err(|e| format!("FT_GetQueueStatus: {e}"))?,
                write: *lib
                    .get::<FnWrite>(b"FT_Write")
                    .map_err(|e| format!("FT_Write: {e}"))?,
                read: *lib
                    .get::<FnRead>(b"FT_Read")
                    .map_err(|e| format!("FT_Read: {e}"))?,
            }
        };

        let mut num_devs: u32 = 0;
        let st = unsafe { (api.create_list)(&mut num_devs) };
        if st != 0 || num_devs == 0 {
            return Err("No FTDI D2XX devices detected".into());
        }

        for idx in 0..num_devs {
            let mut handle: FtHandle = std::ptr::null_mut();
            if unsafe { (api.open)(idx as i32, &mut handle) } != 0 || handle.is_null() {
                continue;
            }
            let mut dev_type: u32 = 0;
            let mut vid_pid: u32 = 0;
            let mut serial = [0u8; 16];
            let mut desc = [0u8; 64];
            let st_info = unsafe {
                (api.get_device_info)(
                    handle,
                    &mut dev_type,
                    &mut vid_pid,
                    serial.as_mut_ptr(),
                    desc.as_mut_ptr(),
                    std::ptr::null_mut(),
                )
            };
            if st_info == 0 {
                let end = desc.iter().position(|&b| b == 0).unwrap_or(desc.len());
                let desc_str = String::from_utf8_lossy(&desc[..end]).trim().to_string();
                if vid_pid == 0x09FB_6001 || desc_str.to_uppercase().contains("USB-BLASTER") {
                    unsafe {
                        let _ = (api.reset_device)(handle);
                        let _ = (api.set_latency_timer)(handle, 1);
                        let _ = (api.set_timeouts)(handle, 400, 400);
                        let _ = (api.purge)(handle, 3);
                    }
                    return Ok(Self {
                        handle,
                        api,
                        _lib: lib,
                        description: if desc_str.is_empty() {
                            "Altera USB-Blaster".into()
                        } else {
                            desc_str
                        },
                    });
                }
            }
            unsafe {
                let _ = (api.close)(handle);
            }
        }

        Err("No Altera USB-Blaster found on FTDI D2XX".into())
    }

    fn purge_rx(&self) -> Result<(), String> {
        let mut avail: u32 = 0;
        let st = unsafe { (self.api.get_queue_status)(self.handle, &mut avail) };
        if st != 0 {
            return Err(format!("FT_GetQueueStatus failed ({st})"));
        }
        if avail > 0 {
            unsafe {
                let _ = (self.api.purge)(self.handle, 1);
            }
        }
        Ok(())
    }

    fn write_all(&self, data: &[u8]) -> Result<(), String> {
        let mut offset = 0usize;
        while offset < data.len() {
            let mut written: u32 = 0;
            let st = unsafe {
                (self.api.write)(
                    self.handle,
                    data[offset..].as_ptr(),
                    (data.len() - offset) as u32,
                    &mut written,
                )
            };
            if st != 0 || written == 0 {
                return Err(format!("FT_Write failed ({st})"));
            }
            offset += written as usize;
        }
        Ok(())
    }

    fn read_exact(&self, expected: usize) -> Result<Vec<u8>, String> {
        let mut out = Vec::with_capacity(expected);
        let mut tmp = [0u8; 256];
        let deadline = Instant::now() + Duration::from_millis(450);
        while out.len() < expected {
            if Instant::now() >= deadline {
                return Err(format!(
                    "USB-Blaster read timeout ({}/{})",
                    out.len(),
                    expected
                ));
            }
            let mut avail: u32 = 0;
            let st_q = unsafe { (self.api.get_queue_status)(self.handle, &mut avail) };
            if st_q != 0 {
                return Err(format!("FT_GetQueueStatus failed ({st_q})"));
            }
            if avail == 0 {
                thread::sleep(Duration::from_micros(150));
                continue;
            }
            let to_read = (expected - out.len()).min(tmp.len()).min(avail as usize) as u32;
            let mut got: u32 = 0;
            let st_r = unsafe { (self.api.read)(self.handle, tmp.as_mut_ptr(), to_read, &mut got) };
            if st_r != 0 {
                return Err(format!("FT_Read failed ({st_r})"));
            }
            out.extend_from_slice(&tmp[..got as usize]);
        }
        Ok(out)
    }

    fn clock_bits_bitbang(
        &self,
        bits: &[(bool, bool)],
        read_tdo: bool,
        pace_repeats: usize,
    ) -> Result<Vec<u8>, String> {
        let mut tdo_out = if read_tdo {
            Vec::with_capacity(bits.len())
        } else {
            Vec::new()
        };
        let rep = pace_repeats.max(1);

        for chunk in bits.chunks(12) {
            let mut tx = Vec::with_capacity(chunk.len() * (rep * 2 + 2));
            for &(tms, tdi) in chunk {
                let v = BASE_BITS
                    | if tms { BIT_TMS } else { 0 }
                    | if tdi { BIT_TDI } else { 0 };
                for _ in 0..rep {
                    tx.push(v);
                }
                tx.push(v | BIT_TCK | if read_tdo { BIT_READ } else { 0 });
                for _ in 1..rep {
                    tx.push(v | BIT_TCK);
                }
                tx.push(v);
            }
            self.write_all(&tx)?;
            if read_tdo {
                let rx = self.read_exact(chunk.len())?;
                for b in rx {
                    tdo_out.push(b & 0x01);
                }
            }
        }
        Ok(tdo_out)
    }

    fn shift_tdo_byteshift(&self, total_bits: usize) -> Result<Vec<u8>, String> {
        let mut tdo_out = Vec::with_capacity(total_bits);
        let full_bytes = total_bits / 8;
        let rem_bits = total_bits % 8;

        if full_bytes > 0 {
            self.write_all(&[BASE_BITS])?;
            let mut left = full_bytes;
            while left > 0 {
                let n = left.min(16);
                let mut tx = vec![0u8; n + 1];
                tx[0] = BIT_SHMODE | BIT_READ | (n as u8);
                self.write_all(&tx)?;
                let rx = self.read_exact(n)?;
                for b in rx {
                    for bit_idx in 0..8 {
                        tdo_out.push((b >> bit_idx) & 1);
                    }
                }
                left -= n;
            }
        }

        if rem_bits > 0 {
            let tail: Vec<(bool, bool)> = vec![(false, false); rem_bits];
            let tail_tdo = self.clock_bits_bitbang(&tail, true, 1)?;
            tdo_out.extend(tail_tdo);
        }
        Ok(tdo_out)
    }

    pub fn reset_to_idle(&self) -> Result<(), String> {
        self.purge_rx()?;
        let seq = [
            (true, false),
            (true, false),
            (true, false),
            (true, false),
            (true, false),
            (true, false),
            (false, false),
        ];
        self.clock_bits_bitbang(&seq, false, 2)?;
        Ok(())
    }

    pub fn detect_chain(&self) -> Result<Vec<(String, String)>, String> {
        self.reset_to_idle()?;
        self.clock_bits_bitbang(&[(true, false), (false, false), (false, false)], false, 2)?;
        let mut tdo = self.shift_tdo_byteshift(511)?;
        let last = self.clock_bits_bitbang(&[(true, false)], true, 2)?;
        tdo.extend(last);
        self.clock_bits_bitbang(&[(true, false), (false, false)], false, 2)?;

        let mut found = Vec::new();
        let mut offset = 0usize;
        while offset + 32 <= tdo.len() {
            if tdo[offset] == 1 {
                let mut val: u32 = 0;
                let mut bin = String::with_capacity(32);
                for bit_i in 0..32 {
                    if tdo[offset + bit_i] == 1 {
                        val |= 1u32 << bit_i;
                    }
                }
                for bit_i in (0..32).rev() {
                    bin.push(if ((val >> bit_i) & 1) == 1 { '1' } else { '0' });
                }
                if val == 0xFFFF_FFFF || val == 0x0000_0000 {
                    break;
                }
                found.push((bin, format!("0x{val:08X}")));
                offset += 32;
            } else {
                if tdo[offset..].iter().all(|&b| b == 0) {
                    break;
                }
                offset += 1;
            }
        }
        Ok(found)
    }

    pub fn shift_ir_chain(&self, opcodes_msb_first: &[String]) -> Result<(), String> {
        self.purge_rx()?;
        let mut ir_tdi_seq: Vec<bool> = Vec::new();
        for op in opcodes_msb_first {
            for ch in op.chars().rev() {
                ir_tdi_seq.push(ch == '1');
            }
        }
        if ir_tdi_seq.is_empty() {
            return Ok(());
        }
        self.clock_bits_bitbang(
            &[(true, false), (true, false), (false, false), (false, false)],
            false,
            2,
        )?;
        let mut bits: Vec<(bool, bool)> = Vec::with_capacity(ir_tdi_seq.len());
        for (i, &tdi) in ir_tdi_seq.iter().enumerate() {
            bits.push((i + 1 == ir_tdi_seq.len(), tdi));
        }
        self.clock_bits_bitbang(&bits, false, 2)?;
        self.clock_bits_bitbang(&[(true, false), (false, false)], false, 2)?;
        Ok(())
    }

    pub fn shift_dr_sample_chain(
        &self,
        dr_lengths: &[usize],
        tck_mhz: f64,
    ) -> Result<Vec<Vec<u8>>, String> {
        let total_bits: usize = dr_lengths.iter().sum();
        if total_bits == 0 {
            return Ok(Vec::new());
        }
        self.purge_rx()?;
        let pace = if tck_mhz <= 0.0 || tck_mhz >= 6.0 {
            1usize
        } else if tck_mhz >= 3.0 {
            2usize
        } else if tck_mhz >= 1.5 {
            3usize
        } else if tck_mhz >= 1.0 {
            4usize
        } else {
            8usize
        };

        self.clock_bits_bitbang(&[(true, false), (false, false), (false, false)], false, pace)?;
        let tdo = if pace == 1 && total_bits > 8 {
            let mut bits = self.shift_tdo_byteshift(total_bits - 1)?;
            let last = self.clock_bits_bitbang(&[(true, false)], true, 1)?;
            bits.extend(last);
            bits
        } else {
            let mut seq: Vec<(bool, bool)> = vec![(false, false); total_bits];
            seq[total_bits - 1] = (true, false);
            self.clock_bits_bitbang(&seq, true, pace)?
        };
        self.clock_bits_bitbang(&[(true, false), (false, false)], false, pace)?;

        if tdo.len() != total_bits {
            return Err(format!(
                "USB-Blaster DR length mismatch: got {} bits, expected {total_bits}",
                tdo.len()
            ));
        }

        let mut out = Vec::with_capacity(dr_lengths.len());
        let mut tdo_rem = tdo;
        for &len in dr_lengths {
            let slice = tdo_rem.drain(..len).collect::<Vec<u8>>();
            out.push(slice);
        }
        Ok(out)
    }
}
'@ | Set-Content -Encoding UTF8 "openwave\src\blaster.rs"

@'
// OpenWave GUI v1.0
// Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

use regex::Regex;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::Path;

#[derive(Debug, Clone, PartialEq)]
pub enum CellFunction {
    Input,
    Output3,
    Bidir,
    Control,
    Internal,
    Other(String),
}

#[derive(Debug, Clone)]
pub struct BoundaryPin {
    pub port_name: String,
    pub pin_number: String,
    pub input_cell: Option<usize>,
    pub output_cell: Option<usize>,
    pub function: CellFunction,
}

#[derive(Debug, Clone, Default)]
pub struct BsdlDevice {
    pub entity_name: String,
    pub idcode_pattern: Option<String>,
    pub instruction_length: usize,
    pub sample_opcode: Option<String>,
    pub bypass_opcode: Option<String>,
    pub boundary_length: usize,
    pub pins: Vec<BoundaryPin>,
    pub file_path: String,
    pub file_name: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BsdlToolVendor {
    Altera,
    Xilinx,
}

impl Default for BsdlToolVendor {
    fn default() -> Self {
        Self::Altera
    }
}

impl BsdlDevice {
    pub fn from_file(path: &Path) -> Result<Self, String> {
        let raw = fs::read_to_string(path).map_err(|e| format!("Failed to read BSDL: {e}"))?;
        let cleaned: String = raw
            .lines()
            .map(|l| l.split("--").next().unwrap_or(""))
            .collect::<Vec<_>>()
            .join(" ");

        let entity_re = Regex::new(r"(?i)entity\s+([A-Za-z0-9_]+)\s+is").unwrap();
        let entity_name = entity_re
            .captures(&cleaned)
            .and_then(|c| c.get(1))
            .map(|m| m.as_str().to_string())
            .unwrap_or_else(|| "Unknown_Device".to_string());

        let ir_len_re =
            Regex::new(r"(?i)attribute\s+INSTRUCTION_LENGTH\s+of\s+\w+\s*:\s*entity\s+is\s+(\d+)")
                .unwrap();
        let mut instruction_length = ir_len_re
            .captures(&cleaned)
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().parse::<usize>().ok())
            .unwrap_or(0);

        let len_re =
            Regex::new(r"(?i)attribute\s+BOUNDARY_LENGTH\s+of\s+\w+\s*:\s*entity\s+is\s+(\d+)")
                .unwrap();
        let boundary_length = len_re
            .captures(&cleaned)
            .and_then(|c| c.get(1))
            .and_then(|m| m.as_str().parse::<usize>().ok())
            .unwrap_or(0);

        let mut sample_opcode = None;
        let mut bypass_opcode = None;
        if let Some(op_pos) = cleaned.to_uppercase().find("INSTRUCTION_OPCODE") {
            let sub = &cleaned[op_pos..];
            if let Some(semi) = sub.find(';') {
                let op_block = sub[..semi].replace('"', " ").replace('&', " ");
                let sample_re = Regex::new(r"(?i)\bSAMPLE(?:/PRELOAD)?\s*\(\s*([01]+)").unwrap();
                if let Some(cap) = sample_re.captures(&op_block) {
                    sample_opcode = Some(cap[1].to_string());
                }
                let bypass_re = Regex::new(r"(?i)\bBYPASS\s*\(\s*([01]+)").unwrap();
                if let Some(cap) = bypass_re.captures(&op_block) {
                    bypass_opcode = Some(cap[1].to_string());
                }
            }
        }
        if instruction_length == 0 {
            if let Some(ref s) = sample_opcode {
                instruction_length = s.len();
            }
        }
        if bypass_opcode.is_none() && instruction_length > 0 {
            bypass_opcode = Some("1".repeat(instruction_length));
        }

        let mut idcode_pattern = None;
        if let Some(id_pos) = cleaned.to_uppercase().find("IDCODE_REGISTER") {
            let sub = &cleaned[id_pos..];
            if let Some(semi) = sub.find(';') {
                let quote_re = Regex::new(r#""([01Xx]+)""#).unwrap();
                let mut bits = String::new();
                for cap in quote_re.captures_iter(&sub[..semi]) {
                    bits.push_str(&cap[1].to_uppercase());
                }
                if bits.len() == 32 {
                    idcode_pattern = Some(bits);
                }
            }
        }

        let mut pin_map: HashMap<String, String> = HashMap::new();
        let pin_entry_re =
            Regex::new(r"([A-Za-z0-9_]+(?:\(\d+\))?)\s*:\s*([A-Za-z0-9_]+)").unwrap();
        if let Some(pm_start) = cleaned.to_uppercase().find("PIN_MAP_STRING") {
            let sub = &cleaned[pm_start..];
            if let Some(end) = sub.find(';') {
                for cap in pin_entry_re.captures_iter(&sub[..end]) {
                    let port = cap[1].to_uppercase();
                    let pin = cap[2].to_string();
                    if port != "PIN_MAP_STRING" && port != "CONSTANT" {
                        pin_map.insert(port, pin);
                    }
                }
            }
        }

        let cell_re = Regex::new(
            r"(\d+)\s*\(\s*[A-Za-z0-9_]+\s*,\s*([A-Za-z0-9_*]+(?:\(\d+\))?)\s*,\s*([A-Za-z0-9_]+)\s*,\s*[01Xx](?:\s*,\s*\d+\s*,\s*[01Xx]\s*,\s*[A-Za-z0-9_]+)?\s*\)",
        )
        .unwrap();

        let mut port_table: HashMap<String, BoundaryPin> = HashMap::new();

        for cap in cell_re.captures_iter(&cleaned) {
            let cell_idx: usize = cap[1].parse().unwrap_or(0);
            let port_raw = cap[2].to_uppercase();
            if port_raw == "*" {
                continue;
            }
            let func_str = cap[3].to_lowercase();

            let entry = port_table
                .entry(port_raw.clone())
                .or_insert_with(|| BoundaryPin {
                    port_name: port_raw.clone(),
                    pin_number: pin_map
                        .get(&port_raw)
                        .cloned()
                        .unwrap_or_else(|| "-".to_string()),
                    input_cell: None,
                    output_cell: None,
                    function: CellFunction::Internal,
                });

            match func_str.as_str() {
                "input" | "observe_only" => {
                    entry.input_cell = Some(cell_idx);
                    entry.function = if entry.output_cell.is_some() {
                        CellFunction::Bidir
                    } else {
                        CellFunction::Input
                    };
                }
                "output2" | "output3" => {
                    entry.output_cell = Some(cell_idx);
                    entry.function = if entry.input_cell.is_some() {
                        CellFunction::Bidir
                    } else {
                        CellFunction::Output3
                    };
                }
                "bidir" => {
                    entry.input_cell = Some(cell_idx);
                    entry.output_cell = Some(cell_idx);
                    entry.function = CellFunction::Bidir;
                }
                "control" | "controlr" => {
                    entry.function = CellFunction::Control;
                }
                other => {
                    entry.function = CellFunction::Other(other.to_string());
                }
            }
        }

        let mut pins: Vec<BoundaryPin> = port_table
            .into_values()
            .filter(|p| !matches!(p.function, CellFunction::Control | CellFunction::Internal))
            .collect();
        pins.sort_by(|a, b| a.port_name.cmp(&b.port_name));

        let file_name = path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("unknown.bsd")
            .to_string();

        Ok(Self {
            entity_name,
            idcode_pattern,
            instruction_length,
            sample_opcode,
            bypass_opcode,
            boundary_length,
            pins,
            file_path: path.to_string_lossy().to_string(),
            file_name,
        })
    }

    pub fn check_idcode_warning(&self, detected_bin: &str, detected_hex: &str) -> Option<String> {
        if detected_bin.len() != 32 {
            return Some(format!(
                "Warning: Chain device IDCODE ({detected_hex}) is not 32 bits; BSDL '{}' assigned anyway.",
                self.entity_name
            ));
        }
        match &self.idcode_pattern {
            Some(pat) if pat.len() == 32 => {
                let matches = pat
                    .chars()
                    .zip(detected_bin.chars())
                    .all(|(p, d)| p == 'X' || p == d);
                if matches {
                    None
                } else {
                    let bsd_hex = u32::from_str_radix(&pat.replace('X', "0"), 2)
                        .map(|v| format!("0x{v:08X}"))
                        .unwrap_or_else(|_| pat.clone());
                    Some(format!(
                        "Warning: IDCODE mismatch (Chain: {detected_hex}, BSDL '{}': {bsd_hex}). Assigned anyway.",
                        self.entity_name
                    ))
                }
            }
            _ => Some(format!(
                "Warning: BSDL '{}' has no IDCODE_REGISTER; assigned to {detected_hex} anyway.",
                self.entity_name
            )),
        }
    }
}

fn sanitize_bsdl_identifier(raw: &str, used_names: &mut HashSet<String>) -> String {
    let mut out = String::with_capacity(raw.len());
    for ch in raw.trim().chars() {
        if ch.is_ascii_alphanumeric() || ch == '_' {
            out.push(ch);
        } else {
            out.push('_');
        }
    }
    while out.contains("__") {
        out = out.replace("__", "_");
    }
    out = out.trim_matches('_').to_string();
    if out.is_empty() {
        out = "USER_PIN".to_string();
    }
    if out
        .chars()
        .next()
        .map(|c| c.is_ascii_digit())
        .unwrap_or(false)
    {
        out.insert_str(0, "NET_");
    }
    let upper = out.to_uppercase();
    const RESERVED: &[&str] = &[
        "ENTITY", "IS", "PORT", "IN", "OUT", "INOUT", "BUFFER", "LINKAGE", "BIT", "BIT_VECTOR",
        "END", "USE", "GENERIC", "CONSTANT", "ATTRIBUTE", "OF", "TO", "DOWNTO", "ALL", "MAP",
    ];
    if RESERVED.contains(&upper.as_str()) {
        out.push_str("_NET");
    }

    let base = out.clone();
    let mut suffix = 2usize;
    while used_names.contains(&out.to_uppercase()) {
        out = format!("{base}_{suffix}");
        suffix += 1;
    }
    used_names.insert(out.to_uppercase());
    out
}

fn is_non_signal_pin_name(upper_name: &str) -> bool {
    upper_name.starts_with("VCC")
        || upper_name.starts_with("GND")
        || upper_name.starts_with("RESERVED")
        || upper_name == "NC"
        || upper_name == "NC+"
        || upper_name == "TDI"
        || upper_name == "TDO"
        || upper_name == "TCK"
        || upper_name == "TMS"
        || upper_name == "TRST"
        || upper_name == "DONE"
        || upper_name == "INIT_B"
        || upper_name == "PROG_B"
        || upper_name == "PROGRAM_B"
        || upper_name.contains("UNUSED")
}

pub fn parse_quartus_pin_file(pin_path: &Path) -> Result<HashMap<String, (String, String)>, String> {
    let content =
        fs::read_to_string(pin_path).map_err(|e| format!("Failed to read .pin file: {e}"))?;
    let mut map: HashMap<String, (String, String)> = HashMap::new();
    let mut used_names: HashSet<String> = HashSet::new();

    for line in content.lines() {
        let trimmed = line.trim();
        if !trimmed.contains(':') || trimmed.starts_with('-') || trimmed.starts_with("Pin Name") {
            continue;
        }
        let cols: Vec<&str> = trimmed.split(':').map(|s| s.trim()).collect();
        if cols.len() < 3 {
            continue;
        }
        let raw_name = cols[0];
        let pin_loc = cols[1].to_uppercase();
        let dir_raw = cols[2].to_lowercase();

        if pin_loc.is_empty() || pin_loc == "--" || raw_name.is_empty() {
            continue;
        }

        if is_non_signal_pin_name(&raw_name.to_uppercase()) {
            continue;
        }

        let dir = if dir_raw.contains("bidir") || dir_raw.contains("inout") {
            "inout"
        } else if dir_raw.contains("output") {
            "out"
        } else if dir_raw.contains("input") {
            "in"
        } else {
            continue;
        };

        let clean_name = sanitize_bsdl_identifier(raw_name, &mut used_names);
        map.insert(pin_loc, (clean_name, dir.to_string()));
    }

    if map.is_empty() {
        return Err("No user I/O pins found in the selected Quartus .pin file.".to_string());
    }
    Ok(map)
}

fn parse_csv_row(line: &str) -> Vec<String> {
    let mut cols = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    for ch in line.chars() {
        if ch == '"' {
            in_quotes = !in_quotes;
        } else if ch == ',' && !in_quotes {
            cols.push(cur.trim().to_string());
            cur.clear();
        } else {
            cur.push(ch);
        }
    }
    cols.push(cur.trim().to_string());
    cols
}

pub fn parse_xilinx_pad_file(pin_path: &Path) -> Result<HashMap<String, (String, String)>, String> {
    let content =
        fs::read_to_string(pin_path).map_err(|e| format!("Failed to read Xilinx file: {e}"))?;
    let mut map: HashMap<String, (String, String)> = HashMap::new();
    let mut used_names: HashSet<String> = HashSet::new();

    let mut pin_col: usize = 0;
    let mut sig_col: usize = 1;
    let mut dir_col: Option<usize> = Some(4);
    let mut is_pipe_table = false;

    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('-') || trimmed.starts_with('#') {
            continue;
        }
        let cols: Vec<String> = if trimmed.contains('|') {
            trimmed
                .trim_matches('|')
                .split('|')
                .map(|s| s.trim().to_string())
                .collect()
        } else if trimmed.contains(',') {
            parse_csv_row(trimmed)
        } else {
            continue;
        };

        let lowers: Vec<String> = cols.iter().map(|c| c.to_lowercase()).collect();
        let found_sig = lowers
            .iter()
            .position(|c| c == "signal name" || c == "signal" || c == "net name");
        let found_pin = lowers
            .iter()
            .position(|c| c == "pin number" || c == "pin" || c == "pin loc");
        if let (Some(sc), Some(pc)) = (found_sig, found_pin) {
            sig_col = sc;
            pin_col = pc;
            dir_col = lowers
                .iter()
                .position(|c| c == "direction" || c == "dir" || c == "i/o direction");
            is_pipe_table = trimmed.contains('|');
            break;
        }
    }

    for line in content.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty()
            || trimmed.starts_with('-')
            || trimmed.starts_with('*')
            || trimmed.starts_with('#')
        {
            continue;
        }

        let cols: Vec<String> = if trimmed.contains('|') {
            trimmed
                .trim_matches('|')
                .split('|')
                .map(|s| s.trim().to_string())
                .collect()
        } else if !is_pipe_table && trimmed.contains(',') {
            parse_csv_row(trimmed)
        } else {
            continue;
        };

        if cols.len() <= pin_col.max(sig_col) {
            continue;
        }

        let pin_loc = cols[pin_col].trim().to_uppercase();
        let raw_name = cols[sig_col].trim();
        let pin_low = pin_loc.to_lowercase();
        let name_low = raw_name.to_lowercase();

        if pin_low == "pin number"
            || pin_low == "pin"
            || name_low == "signal name"
            || name_low == "signal"
            || pin_loc.is_empty()
            || pin_loc == "--"
            || raw_name.is_empty()
        {
            continue;
        }

        if is_non_signal_pin_name(&raw_name.to_uppercase()) {
            continue;
        }

        let dir = if let Some(dc) = dir_col {
            if dc < cols.len() {
                let d = cols[dc].to_lowercase();
                if d.contains("bidir") || d.contains("inout") {
                    "inout"
                } else if d.contains("output") || d == "out" {
                    "out"
                } else if d.contains("input") || d == "in" {
                    "in"
                } else if d.is_empty() {
                    "inout"
                } else {
                    continue;
                }
            } else {
                continue;
            }
        } else {
            "inout"
        };

        let clean_name = sanitize_bsdl_identifier(raw_name, &mut used_names);
        map.insert(pin_loc, (clean_name, dir.to_string()));
    }

    if map.is_empty() {
        return Err("No user I/O pins found in the selected Xilinx .csv / .pad file.".to_string());
    }
    Ok(map)
}

pub fn generate_post_config_bsdl(
    vendor: BsdlToolVendor,
    bsdl_path: &Path,
    pin_path: &Path,
    out_path: &Path,
) -> Result<usize, String> {
    let (pin_lookup, vendor_label) = match vendor {
        BsdlToolVendor::Altera => (parse_quartus_pin_file(pin_path)?, "Altera"),
        BsdlToolVendor::Xilinx => (parse_xilinx_pad_file(pin_path)?, "Xilinx"),
    };

    let mut bsdl_text =
        fs::read_to_string(bsdl_path).map_err(|e| format!("Failed to read BSDL file: {e}"))?;

    let cleaned_no_comments: String = bsdl_text
        .lines()
        .map(|l| l.split("--").next().unwrap_or(""))
        .collect::<Vec<_>>()
        .join(" ");

    let mut old_to_new: Vec<(String, String, String)> = Vec::new();
    let pin_entry_re = Regex::new(r"([A-Za-z0-9_]+)\s*:\s*([A-Za-z0-9_]+)").unwrap();
    if let Some(pm_start) = cleaned_no_comments.to_uppercase().find("PIN_MAP_STRING") {
        let sub = &cleaned_no_comments[pm_start..];
        if let Some(end) = sub.find(';') {
            for cap in pin_entry_re.captures_iter(&sub[..end]) {
                let old_port = cap[1].to_string();
                let pin_loc = cap[2].to_uppercase();
                if old_port.eq_ignore_ascii_case("PIN_MAP_STRING")
                    || old_port.eq_ignore_ascii_case("CONSTANT")
                {
                    continue;
                }
                if let Some((new_port, new_dir)) = pin_lookup.get(&pin_loc) {
                    old_to_new.push((old_port, new_port.clone(), new_dir.clone()));
                }
            }
        }
    }

    if old_to_new.is_empty() {
        return Err(format!(
            "No matching pin locations found between the BSDL PIN_MAP_STRING and {vendor_label} pin file."
        ));
    }

    old_to_new.sort_by(|a, b| b.0.len().cmp(&a.0.len()));

    for (idx, (old_port, _, new_dir)) in old_to_new.iter().enumerate() {
        let placeholder = format!("__OW_TMP_PORT_{idx}__");
        let port_decl_pat = format!(
            r"(?i)\b{}\b(\s*:\s*)(?:in|out|inout|buffer|linkage)(\s+bit\b)",
            regex::escape(old_port)
        );
        if let Ok(re) = Regex::new(&port_decl_pat) {
            bsdl_text = re
                .replace_all(&bsdl_text, format!("{placeholder}${{1}}{new_dir}${{2}}"))
                .to_string();
        }
        let word_pat = format!(r"(?i)\b{}\b", regex::escape(old_port));
        if let Ok(re) = Regex::new(&word_pat) {
            bsdl_text = re.replace_all(&bsdl_text, placeholder.as_str()).to_string();
        }
    }

    for (idx, (_, new_port, _)) in old_to_new.iter().enumerate() {
        let placeholder = format!("__OW_TMP_PORT_{idx}__");
        bsdl_text = bsdl_text.replace(&placeholder, new_port);
    }

    let banner = format!(
        "-- Post-Configuration BSDL generated by OpenWave BSDLtool ({vendor_label})\n-- Source BSDL: {}\n-- Source PIN : {}\n-- Renamed {} user pins\n\n",
        bsdl_path.display(),
        pin_path.display(),
        old_to_new.len()
    );
    let final_output = format!("{banner}{bsdl_text}");
    fs::write(out_path, final_output)
        .map_err(|e| format!("Failed to write output BSDL: {e}"))?;

    Ok(old_to_new.len())
}
'@ | Set-Content -Encoding UTF8 "openwave\src\bsdl.rs"

@'
// OpenWave GUI v1.0
// Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

use crate::blaster::NativeBlaster;
use crate::bsdl::BsdlDevice;
use crossbeam_channel::{Receiver, Sender};
use portable_pty::{native_pty_system, Child as PtyChild, CommandBuilder, MasterPty, PtySize};
use regex::Regex;
use std::collections::{BTreeMap, HashMap, VecDeque};
use std::io::{Read, Write};
use std::path::PathBuf;
use std::sync::{Arc, RwLock};
use std::thread;
use std::time::{Duration, Instant};

const MAX_SAMPLES: usize = 250_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ChainLinkState {
    Idle,
    Broken,
    Live,
}

#[derive(Debug, Clone)]
pub struct DetectedDevice {
    pub index: usize,
    pub idcode_bin: String,
    pub idcode_hex: String,
    pub description: String,
    pub assigned_bsdl: Option<BsdlDevice>,
    pub warning_msg: Option<String>,
}

#[derive(Debug, Clone)]
pub struct SampleFrame {
    pub timestamp_sec: f64,
    pub part_bits: HashMap<usize, Vec<u8>>,
}

#[derive(Debug, Clone, Default)]
pub struct ScanStats {
    pub scans_per_sec: f64,
    pub last_scan_ms: f64,
    pub total_scans: u64,
}

#[derive(Clone)]
struct SavedBsdlSpec {
    path: PathBuf,
    expected_idcode_hex: Option<String>,
    parsed: BsdlDevice,
}

#[derive(Debug)]
pub enum WorkerCmd {
    DetectChain {
        cable: String,
        tck_mhz: f64,
    },
    LoadProject {
        cable: String,
        tck_mhz: f64,
        assignments: Vec<(usize, PathBuf, Option<String>)>,
    },
    AssignBsdl {
        part_idx: usize,
        path: PathBuf,
        expected_idcode_hex: Option<String>,
    },
    ClearBsdl {
        part_idx: usize,
    },
    SetPolling {
        active: bool,
        cable: String,
        tck_mhz: f64,
    },
    Disconnect,
    RawCommand(String),
}

#[derive(Debug, Clone)]
pub enum WorkerEvent {
    Log(String),
    AdapterStatus { connected: bool, summary: String },
    ChainStatus { state: ChainLinkState, label: String },
    ChainUpdated(Vec<DetectedDevice>),
}

pub struct UrJtagHandle {
    pub cmd_tx: Sender<WorkerCmd>,
    pub evt_rx: Receiver<WorkerEvent>,
    pub samples: Arc<RwLock<VecDeque<SampleFrame>>>,
    pub stats: Arc<RwLock<ScanStats>>,
}

struct JtagProc {
    child: Box<dyn PtyChild + Send + Sync>,
    _master: Box<dyn MasterPty + Send>,
    writer: Box<dyn Write + Send>,
    line_rx: Receiver<String>,
}

impl JtagProc {
    fn shutdown(mut self) {
        let _ = write!(self.writer, "quit\r\n");
        let _ = self.writer.flush();
        for _ in 0..16 {
            if let Ok(Some(_)) = self.child.try_wait() {
                return;
            }
            thread::sleep(Duration::from_millis(50));
        }
        let _ = self.child.kill();
    }
}

enum ActiveBackend {
    None,
    Native(NativeBlaster),
    UrJtag(JtagProc),
}

impl ActiveBackend {
    fn is_connected(&self) -> bool {
        !matches!(self, ActiveBackend::None)
    }
    fn shutdown(&mut self) {
        let prev = std::mem::replace(self, ActiveBackend::None);
        match prev {
            ActiveBackend::UrJtag(p) => p.shutdown(),
            ActiveBackend::Native(nb) => drop(nb),
            ActiveBackend::None => {}
        }
    }
}

impl UrJtagHandle {
    pub fn spawn() -> Self {
        let (cmd_tx, cmd_rx) = crossbeam_channel::unbounded::<WorkerCmd>();
        let (evt_tx, evt_rx) = crossbeam_channel::unbounded::<WorkerEvent>();
        let samples = Arc::new(RwLock::new(VecDeque::with_capacity(MAX_SAMPLES)));
        let samples_clone = Arc::clone(&samples);
        let stats = Arc::new(RwLock::new(ScanStats::default()));
        let stats_clone = Arc::clone(&stats);

        thread::spawn(move || {
            let mut backend = ActiveBackend::None;
            let mut current_cable = "usbblaster (Native)".to_string();
            let mut current_tck_mhz = 0.0_f64;
            let mut watch_chain = false;
            let mut polling = false;
            let mut chain_state = ChainLinkState::Idle;
            let mut sample_ir_armed = false;
            let mut native_fallback_logged = false;
            let mut detect_fail_logged = false;

            let mut desired_assignments: BTreeMap<usize, SavedBsdlSpec> = BTreeMap::new();
            let mut devices: Vec<DetectedDevice> = Vec::new();
            let start_time = Instant::now();

            let mut last_cable_retry = Instant::now() - Duration::from_secs(10);
            let mut consecutive_uniform_scans: u32 = 0;
            let mut uniform_check_cooldown: u32 = 0;
            let mut consecutive_scan_failures: u32 = 0;
            let mut mismatch_log_count: u32 = 0;

            loop {
                while let Ok(cmd) = cmd_rx.try_recv() {
                    match cmd {
                        WorkerCmd::DetectChain { cable, tck_mhz } => {
                            current_cable = cable;
                            current_tck_mhz = tck_mhz;
                            polling = false;
                            sample_ir_armed = false;
                            watch_chain = true;
                            consecutive_uniform_scans = 0;
                            uniform_check_cooldown = 0;
                            consecutive_scan_failures = 0;
                            native_fallback_logged = false;
                            detect_fail_logged = false;

                            backend.shutdown();
                            match open_selected_backend(
                                &current_cable,
                                current_tck_mhz,
                                &evt_tx,
                                &mut native_fallback_logged,
                            ) {
                                Ok(b) => backend = b,
                                Err(msg) => {
                                    last_cable_retry = Instant::now();
                                    chain_state = ChainLinkState::Broken;
                                    let _ = evt_tx.send(WorkerEvent::AdapterStatus {
                                        connected: false,
                                        summary: format!(
                                            "Dongle '{current_cable}': {msg} (retrying...)"
                                        ),
                                    });
                                    let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                        state: ChainLinkState::Broken,
                                        label: "JTAG chain is broken (waiting for adapter/power...)"
                                            .into(),
                                    });
                                    continue;
                                }
                            }

                            if detect_and_apply_backend(
                                &mut backend,
                                &evt_tx,
                                &desired_assignments,
                                &mut devices,
                                false,
                            ) {
                                chain_state = ChainLinkState::Live;
                                watch_chain = false;
                                detect_fail_logged = false;
                                let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                    state: ChainLinkState::Live,
                                    label: "JTAG chain is live".into(),
                                });
                            } else {
                                chain_state = ChainLinkState::Broken;
                                detect_fail_logged = true;
                                let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                    state: ChainLinkState::Broken,
                                    label: "JTAG chain is broken (waiting for target power...)"
                                        .into(),
                                });
                            }
                        }
                        WorkerCmd::LoadProject {
                            cable,
                            tck_mhz,
                            assignments,
                        } => {
                            current_cable = cable;
                            current_tck_mhz = tck_mhz;
                            polling = false;
                            sample_ir_armed = false;
                            watch_chain = true;
                            consecutive_scan_failures = 0;
                            native_fallback_logged = false;
                            detect_fail_logged = false;
                            desired_assignments.clear();
                            devices.clear();

                            for (part_idx, path, expected_idcode_hex) in assignments {
                                match BsdlDevice::from_file(&path) {
                                    Ok(parsed) => {
                                        desired_assignments.insert(
                                            part_idx,
                                            SavedBsdlSpec {
                                                path,
                                                expected_idcode_hex,
                                                parsed,
                                            },
                                        );
                                    }
                                    Err(e) => {
                                        let _ = evt_tx.send(WorkerEvent::Log(format!(
                                            "Warning: Could not read BSDL for DEV{part_idx}: {e}"
                                        )));
                                    }
                                }
                            }

                            rebuild_offline_devices(&desired_assignments, &mut devices);
                            let _ = evt_tx.send(WorkerEvent::ChainUpdated(devices.clone()));

                            backend.shutdown();
                            match open_selected_backend(
                                &current_cable,
                                current_tck_mhz,
                                &evt_tx,
                                &mut native_fallback_logged,
                            ) {
                                Ok(b) => backend = b,
                                Err(msg) => {
                                    last_cable_retry = Instant::now();
                                    chain_state = ChainLinkState::Broken;
                                    let _ = evt_tx.send(WorkerEvent::AdapterStatus {
                                        connected: false,
                                        summary: format!(
                                            "Dongle '{current_cable}': {msg} (retrying...)"
                                        ),
                                    });
                                    let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                        state: ChainLinkState::Broken,
                                        label: "JTAG chain is broken (waiting for adapter/power...)"
                                            .into(),
                                    });
                                    continue;
                                }
                            }

                            if detect_and_apply_backend(
                                &mut backend,
                                &evt_tx,
                                &desired_assignments,
                                &mut devices,
                                false,
                            ) {
                                chain_state = ChainLinkState::Live;
                                watch_chain = false;
                                detect_fail_logged = false;
                                let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                    state: ChainLinkState::Live,
                                    label: "JTAG chain is live".into(),
                                });
                            } else {
                                chain_state = ChainLinkState::Broken;
                                detect_fail_logged = true;
                                let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                    state: ChainLinkState::Broken,
                                    label: "JTAG chain is broken (waiting for target power...)"
                                        .into(),
                                });
                            }
                        }
                        WorkerCmd::AssignBsdl {
                            part_idx,
                            path,
                            expected_idcode_hex,
                        } => match BsdlDevice::from_file(&path) {
                            Ok(parsed) => {
                                let spec = SavedBsdlSpec {
                                    path: path.clone(),
                                    expected_idcode_hex: expected_idcode_hex.clone(),
                                    parsed,
                                };
                                desired_assignments.insert(part_idx, spec.clone());
                                sample_ir_armed = false;

                                if chain_state == ChainLinkState::Live {
                                    if let ActiveBackend::UrJtag(ref mut p) = backend {
                                        configure_part_in_urjtag(
                                            p,
                                            part_idx,
                                            &spec.parsed,
                                            &evt_tx,
                                        );
                                    }
                                    if let Some(dev) =
                                        devices.iter_mut().find(|d| d.index == part_idx)
                                    {
                                        apply_spec_to_device(dev, &spec, &evt_tx);
                                    }
                                    if polling {
                                        arm_sample_backend(&mut backend, &devices, &evt_tx);
                                        sample_ir_armed = true;
                                    }
                                } else {
                                    rebuild_offline_devices(&desired_assignments, &mut devices);
                                }
                                let _ = evt_tx.send(WorkerEvent::ChainUpdated(devices.clone()));
                            }
                            Err(e) => {
                                let _ = evt_tx.send(WorkerEvent::Log(format!("BSDL Error: {e}")));
                            }
                        },
                        WorkerCmd::ClearBsdl { part_idx } => {
                            desired_assignments.remove(&part_idx);
                            sample_ir_armed = false;
                            if let Some(dev) = devices.iter_mut().find(|d| d.index == part_idx) {
                                dev.assigned_bsdl = None;
                                dev.warning_msg = None;
                            }
                            let _ = evt_tx.send(WorkerEvent::ChainUpdated(devices.clone()));
                        }
                        WorkerCmd::SetPolling {
                            active,
                            cable,
                            tck_mhz,
                        } => {
                            current_cable = cable;
                            current_tck_mhz = tck_mhz;
                            polling = active;
                            consecutive_uniform_scans = 0;
                            uniform_check_cooldown = 0;
                            consecutive_scan_failures = 0;
                            mismatch_log_count = 0;

                            if polling {
                                watch_chain = true;
                                if chain_state == ChainLinkState::Live {
                                    if let ActiveBackend::UrJtag(ref mut p) = backend {
                                        if current_tck_mhz > 0.0 {
                                            let hz = (current_tck_mhz * 1_000_000.0).round() as u64;
                                            let _ = send_cmd_sync(
                                                p,
                                                &evt_tx,
                                                &format!("frequency {hz}"),
                                                500,
                                                false,
                                            );
                                        }
                                    }
                                    arm_sample_backend(&mut backend, &devices, &evt_tx);
                                    sample_ir_armed = true;
                                } else {
                                    sample_ir_armed = false;
                                    let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                        state: ChainLinkState::Broken,
                                        label: "JTAG chain is broken - Armed, waiting for target power..."
                                            .into(),
                                    });
                                }
                            } else {
                                watch_chain = false;
                                if chain_state == ChainLinkState::Broken {
                                    let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                        state: ChainLinkState::Broken,
                                        label: "JTAG chain is broken (paused)".into(),
                                    });
                                }
                            }
                        }
                        WorkerCmd::Disconnect => {
                            polling = false;
                            watch_chain = false;
                            sample_ir_armed = false;
                            chain_state = ChainLinkState::Idle;
                            detect_fail_logged = false;
                            devices.clear();
                            desired_assignments.clear();
                            backend.shutdown();
                            let _ = evt_tx.send(WorkerEvent::AdapterStatus {
                                connected: false,
                                summary: "Dongle: Idle (Disconnected)".into(),
                            });
                            let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                state: ChainLinkState::Idle,
                                label: "Chain: Idle".into(),
                            });
                            let _ = evt_tx.send(WorkerEvent::ChainUpdated(Vec::new()));
                        }
                        WorkerCmd::RawCommand(raw) => {
                            if raw.to_uppercase().contains("EXTEST") {
                                let _ = evt_tx.send(WorkerEvent::Log(
                                    "BLOCKED: EXTEST is disabled for hardware safety.".into(),
                                ));
                            } else if let ActiveBackend::UrJtag(ref mut p) = backend {
                                let _ = send_cmd_sync(p, &evt_tx, &raw, 1000, false);
                            } else {
                                let _ = evt_tx.send(WorkerEvent::Log(
                                    "Console raw commands apply when using UrJTAG backend.".into(),
                                ));
                            }
                        }
                    }
                }

                if (watch_chain || polling) && !backend.is_connected() {
                    if last_cable_retry.elapsed() >= Duration::from_millis(500) {
                        last_cable_retry = Instant::now();
                        backend.shutdown();
                        if let Ok(b) = open_selected_backend(
                            &current_cable,
                            current_tck_mhz,
                            &evt_tx,
                            &mut native_fallback_logged,
                        ) {
                            backend = b;
                        }
                    }
                    thread::sleep(Duration::from_millis(20));
                    continue;
                }

                if (watch_chain || polling)
                    && backend.is_connected()
                    && chain_state != ChainLinkState::Live
                {
                    if detect_and_apply_backend(
                        &mut backend,
                        &evt_tx,
                        &desired_assignments,
                        &mut devices,
                        detect_fail_logged,
                    ) {
                        chain_state = ChainLinkState::Live;
                        consecutive_scan_failures = 0;
                        detect_fail_logged = false;
                        if !polling {
                            watch_chain = false;
                        } else {
                            arm_sample_backend(&mut backend, &devices, &evt_tx);
                            sample_ir_armed = true;
                        }
                        let _ = evt_tx.send(WorkerEvent::ChainStatus {
                            state: ChainLinkState::Live,
                            label: "JTAG chain is live".into(),
                        });
                    } else {
                        detect_fail_logged = true;
                        thread::sleep(Duration::from_millis(10));
                    }
                    continue;
                }

                if polling && backend.is_connected() && chain_state == ChainLinkState::Live {
                    let has_active = devices.iter().any(|d| d.assigned_bsdl.is_some());
                    if !has_active {
                        thread::sleep(Duration::from_millis(20));
                        continue;
                    }

                    if !sample_ir_armed {
                        arm_sample_backend(&mut backend, &devices, &evt_tx);
                        sample_ir_armed = true;
                    }

                    let scan_begin = Instant::now();
                    let mut frame_map: HashMap<usize, Vec<u8>> = HashMap::new();
                    let mut all_uniform = true;
                    let mut scan_failed = false;
                    let mut len_mismatch = false;

                    match backend {
                        ActiveBackend::Native(ref nb) => {
                            let dr_lens: Vec<usize> = devices
                                .iter()
                                .map(|d| {
                                    d.assigned_bsdl
                                        .as_ref()
                                        .map(|b| b.boundary_length.max(1))
                                        .unwrap_or(1)
                                })
                                .collect();
                            match nb.shift_dr_sample_chain(&dr_lens, current_tck_mhz) {
                                Ok(vecs) => {
                                    for (dev, bits) in devices.iter().zip(vecs.into_iter()) {
                                        if dev.assigned_bsdl.is_some() && !bits.is_empty() {
                                            let first = bits[0];
                                            if bits.iter().any(|&b| b != first) {
                                                all_uniform = false;
                                            }
                                            frame_map.insert(dev.index, bits);
                                        }
                                    }
                                }
                                Err(e) => {
                                    let _ = evt_tx.send(WorkerEvent::Log(format!(
                                        "Native USB-Blaster error: {e}"
                                    )));
                                    scan_failed = true;
                                }
                            }
                        }
                        ActiveBackend::UrJtag(ref mut p) => {
                            let active_parts: Vec<(usize, usize)> = devices
                                .iter()
                                .filter_map(|d| {
                                    d.assigned_bsdl
                                        .as_ref()
                                        .map(|b| (d.index, b.boundary_length))
                                })
                                .collect();
                            while p.line_rx.try_recv().is_ok() {}
                            let _ = write!(p.writer, "shift dr\r\n");

                            for &(part_idx, expected_len) in &active_parts {
                                let _ = write!(
                                    p.writer,
                                    "part {part_idx}\r\nendian\r\ndr\r\nendian\r\n"
                                );
                                let _ = p.writer.flush();

                                let mut in_dr = false;
                                let mut got_end = false;
                                let mut bit_str = String::new();
                                let mut err_lines = Vec::new();
                                let deadline = Instant::now() + Duration::from_millis(1200);

                                while Instant::now() < deadline {
                                    if let Ok(line) = p.line_rx.recv_timeout(Duration::from_millis(4))
                                    {
                                        let no_prompt = line
                                            .trim()
                                            .trim_start_matches("jtag>")
                                            .trim_end_matches("jtag>")
                                            .trim();
                                        let compact: String = no_prompt
                                            .to_lowercase()
                                            .chars()
                                            .filter(|c| !c.is_whitespace())
                                            .collect();
                                        if compact.contains("endianessforexternalfiles:")
                                            || compact.contains("endiannessforexternalfiles:")
                                        {
                                            if !in_dr {
                                                in_dr = true;
                                                continue;
                                            } else {
                                                got_end = true;
                                                break;
                                            }
                                        }
                                        if !in_dr {
                                            continue;
                                        }
                                        if no_prompt.is_empty()
                                            || no_prompt == "dr"
                                            || no_prompt == "endian"
                                        {
                                            continue;
                                        }
                                        if no_prompt.chars().all(|c| c == '0' || c == '1') {
                                            bit_str.push_str(no_prompt);
                                        } else {
                                            err_lines.push(no_prompt.to_string());
                                        }
                                    }
                                }

                                if !got_end || bit_str.is_empty() {
                                    if !err_lines.is_empty() {
                                        let _ = evt_tx.send(WorkerEvent::Log(format!(
                                            "DR error on DEV{part_idx}: {}",
                                            err_lines.join(" | ")
                                        )));
                                    }
                                    scan_failed = true;
                                    break;
                                }

                                if expected_len > 0 && bit_str.len() != expected_len {
                                    mismatch_log_count += 1;
                                    if mismatch_log_count <= 5 || mismatch_log_count % 50 == 0 {
                                        let _ = evt_tx.send(WorkerEvent::Log(format!(
                                            "Discarded corrupted frame on DEV{part_idx}: got {} bits, expected {expected_len}.",
                                            bit_str.len()
                                        )));
                                    }
                                    len_mismatch = true;
                                    break;
                                }

                                let bits: Vec<u8> = bit_str
                                    .chars()
                                    .rev()
                                    .map(|c| if c == '1' { 1 } else { 0 })
                                    .collect();
                                let first = bits[0];
                                if bits.iter().any(|&b| b != first) {
                                    all_uniform = false;
                                }
                                frame_map.insert(part_idx, bits);
                            }
                        }
                        ActiveBackend::None => {
                            scan_failed = true;
                        }
                    }

                    if len_mismatch {
                        if let ActiveBackend::UrJtag(ref mut p) = backend {
                            resync_jtag_pty(p);
                        }
                        thread::sleep(Duration::from_millis(5));
                        continue;
                    }

                    if scan_failed {
                        if let ActiveBackend::UrJtag(ref mut p) = backend {
                            resync_jtag_pty(p);
                        }
                        consecutive_scan_failures += 1;
                        if consecutive_scan_failures >= 3 {
                            chain_state = ChainLinkState::Broken;
                            sample_ir_armed = false;
                            consecutive_scan_failures = 0;
                            let _ = evt_tx.send(WorkerEvent::Log(
                                "JTAG chain lost. Waiting for power...".into(),
                            ));
                            let _ = evt_tx.send(WorkerEvent::ChainStatus {
                                state: ChainLinkState::Broken,
                                label: "JTAG chain is broken - Armed, waiting for target power..."
                                    .into(),
                            });
                        }
                        continue;
                    }

                    consecutive_scan_failures = 0;

                    let mut chain_still_live = true;
                    if all_uniform && !frame_map.is_empty() {
                        if uniform_check_cooldown > 0 {
                            uniform_check_cooldown -= 1;
                        } else {
                            consecutive_uniform_scans += 1;
                            if consecutive_uniform_scans >= 3 {
                                consecutive_uniform_scans = 0;
                                if !verify_backend_still_live(&mut backend, &evt_tx) {
                                    chain_still_live = false;
                                } else {
                                    arm_sample_backend(&mut backend, &devices, &evt_tx);
                                    uniform_check_cooldown = 40;
                                }
                            }
                        }
                    } else {
                        consecutive_uniform_scans = 0;
                        uniform_check_cooldown = 0;
                    }

                    if !chain_still_live {
                        chain_state = ChainLinkState::Broken;
                        sample_ir_armed = false;
                        consecutive_uniform_scans = 0;
                        uniform_check_cooldown = 0;
                        let _ = evt_tx.send(WorkerEvent::Log(
                            "JTAG chain lost (power off or disconnected). Waiting for power..."
                                .into(),
                        ));
                        let _ = evt_tx.send(WorkerEvent::ChainStatus {
                            state: ChainLinkState::Broken,
                            label: "JTAG chain is broken - Armed, waiting for target power..."
                                .into(),
                        });
                        continue;
                    }

                    let scan_elapsed_ms = scan_begin.elapsed().as_secs_f64() * 1000.0;
                    if !frame_map.is_empty() {
                        if let Ok(mut buf) = samples_clone.write() {
                            if buf.len() >= MAX_SAMPLES {
                                buf.pop_front();
                            }
                            buf.push_back(SampleFrame {
                                timestamp_sec: start_time.elapsed().as_secs_f64(),
                                part_bits: frame_map,
                            });
                        }
                        if let Ok(mut st) = stats_clone.write() {
                            st.total_scans += 1;
                            st.last_scan_ms = scan_elapsed_ms;
                            if scan_elapsed_ms > 0.0 {
                                let inst_hz = 1000.0 / scan_elapsed_ms;
                                st.scans_per_sec = if st.scans_per_sec == 0.0 {
                                    inst_hz
                                } else {
                                    st.scans_per_sec * 0.85 + inst_hz * 0.15
                                };
                            }
                        }
                    }
                    thread::sleep(Duration::from_millis(1));
                } else {
                    thread::sleep(Duration::from_millis(15));
                }
            }
        });

        Self {
            cmd_tx,
            evt_rx,
            samples,
            stats,
        }
    }
}

fn open_selected_backend(
    cable: &str,
    tck_mhz: f64,
    evt_tx: &Sender<WorkerEvent>,
    native_fallback_logged: &mut bool,
) -> Result<ActiveBackend, String> {
    if cable == "usbblaster (Native)" {
        match NativeBlaster::open() {
            Ok(nb) => {
                let summary = format!("Dongle: {} (Native ftd2xx)", nb.description);
                let _ = evt_tx.send(WorkerEvent::Log(format!("Opened {summary}")));
                let _ = evt_tx.send(WorkerEvent::AdapterStatus {
                    connected: true,
                    summary,
                });
                return Ok(ActiveBackend::Native(nb));
            }
            Err(e) => {
                if !*native_fallback_logged {
                    *native_fallback_logged = true;
                    let _ = evt_tx.send(WorkerEvent::Log(format!(
                        "Native USB-Blaster unavailable ({e}); falling back to UrJTAG..."
                    )));
                }
                return try_connect_urjtag("usbblaster", tck_mhz, evt_tx)
                    .map(ActiveBackend::UrJtag);
            }
        }
    }

    let urj_cable = if cable == "usbblaster (UrJTAG)" {
        "usbblaster"
    } else {
        cable
    };
    try_connect_urjtag(urj_cable, tck_mhz, evt_tx).map(ActiveBackend::UrJtag)
}

fn try_connect_urjtag(
    cable: &str,
    tck_mhz: f64,
    evt_tx: &Sender<WorkerEvent>,
) -> Result<JtagProc, String> {
    let mut p = launch_jtag_process()?;
    let _ = send_cmd_sync(&mut p, evt_tx, "endian", 1500, true);

    let (cable_out, cable_done) =
        send_cmd_sync_status(&mut p, evt_tx, &format!("cable {cable}"), 4000, false);
    let cable_err = cable_out.iter().any(|l| {
        let low = l.to_lowercase();
        low.contains("error") || low.contains("couldn't") || low.contains("failed")
    });

    if !cable_done {
        let _ = evt_tx.send(WorkerEvent::Log(format!(
            "Cable {cable} timed out waiting for completion."
        )));
    }
    if cable_err || !cable_done {
        p.shutdown();
        return Err("cable init failed".into());
    }

    if tck_mhz > 0.0 {
        let hz = (tck_mhz * 1_000_000.0).round() as u64;
        let _ = send_cmd_sync(&mut p, evt_tx, &format!("frequency {hz}"), 500, false);
    }

    let dongle_detail = cable_out
        .iter()
        .map(|s| s.trim())
        .find(|s| {
            !s.is_empty()
                && !s.starts_with("jtag>")
                && !s.eq_ignore_ascii_case(&format!("cable {cable}"))
        })
        .map(|s| format!("Dongle: {cable} ({s})"))
        .unwrap_or_else(|| format!("Dongle: {cable} (Connected)"));

    let _ = evt_tx.send(WorkerEvent::AdapterStatus {
        connected: true,
        summary: dongle_detail,
    });

    Ok(p)
}

fn rebuild_offline_devices(
    desired: &BTreeMap<usize, SavedBsdlSpec>,
    devices: &mut Vec<DetectedDevice>,
) {
    devices.clear();
    for (&part_idx, spec) in desired {
        devices.push(DetectedDevice {
            index: part_idx,
            idcode_bin: String::new(),
            idcode_hex: "Pending".into(),
            description: "Waiting for target power".into(),
            assigned_bsdl: Some(spec.parsed.clone()),
            warning_msg: None,
        });
    }
}

fn apply_spec_to_device(
    dev: &mut DetectedDevice,
    spec: &SavedBsdlSpec,
    evt_tx: &Sender<WorkerEvent>,
) {
    let mut warnings = Vec::new();
    if let Some(w) = spec
        .parsed
        .check_idcode_warning(&dev.idcode_bin, &dev.idcode_hex)
    {
        warnings.push(w);
    }
    if let Some(ref exp_hex) = spec.expected_idcode_hex {
        if !exp_hex.eq_ignore_ascii_case(&dev.idcode_hex) {
            warnings.push(format!(
                "Warning: Saved project expected {exp_hex}, detected {}.",
                dev.idcode_hex
            ));
        }
    }
    let combined_warn = if warnings.is_empty() {
        None
    } else {
        let joined = warnings.join(" ");
        let _ = evt_tx.send(WorkerEvent::Log(joined.clone()));
        Some(joined)
    };
    dev.warning_msg = combined_warn;
    dev.assigned_bsdl = Some(spec.parsed.clone());
}

fn configure_part_in_urjtag(
    p: &mut JtagProc,
    part_idx: usize,
    bsdl: &BsdlDevice,
    evt_tx: &Sender<WorkerEvent>,
) {
    let ir_len = bsdl.instruction_length;
    let bsr_len = bsdl.boundary_length;
    let sample_op = bsdl.sample_opcode.clone().unwrap_or_default();
    let bypass_op = bsdl
        .bypass_opcode
        .clone()
        .unwrap_or_else(|| "1".repeat(ir_len.max(1)));

    if ir_len == 0 || bsr_len == 0 || sample_op.is_empty() {
        let _ = evt_tx.send(WorkerEvent::Log(format!(
            "ERROR: BSDL '{}' missing INSTRUCTION_LENGTH ({ir_len}), BOUNDARY_LENGTH ({bsr_len}), or SAMPLE opcode.",
            bsdl.file_name
        )));
        return;
    }

    let _ = evt_tx.send(WorkerEvent::Log(format!(
        "Configuring DEV{part_idx} directly: IR={ir_len}, BSR={bsr_len}, SAMPLE={sample_op}"
    )));
    let _ = send_cmd_sync(p, evt_tx, &format!("part {part_idx}"), 300, false);
    let _ = send_cmd_sync(p, evt_tx, &format!("instruction length {ir_len}"), 300, false);
    let _ = send_cmd_sync(p, evt_tx, "register BR 1", 300, false);
    let _ = send_cmd_sync(p, evt_tx, &format!("register BSR {bsr_len}"), 300, false);
    let _ = send_cmd_sync(p, evt_tx, &format!("instruction BYPASS {bypass_op} BR"), 300, false);
    let _ = send_cmd_sync(p, evt_tx, &format!("instruction SAMPLE {sample_op} BSR"), 300, false);
}

fn arm_sample_backend(
    backend: &mut ActiveBackend,
    devices: &[DetectedDevice],
    evt_tx: &Sender<WorkerEvent>,
) {
    match backend {
        ActiveBackend::Native(ref nb) => {
            let mut opcodes: Vec<String> = Vec::with_capacity(devices.len());
            for dev in devices {
                if let Some(ref b) = dev.assigned_bsdl {
                    let op = b
                        .sample_opcode
                        .clone()
                        .unwrap_or_else(|| "1".repeat(b.instruction_length.max(1)));
                    opcodes.push(op);
                } else {
                    opcodes.push("1111111111".to_string());
                }
            }
            if let Err(e) = nb.shift_ir_chain(&opcodes) {
                let _ = evt_tx.send(WorkerEvent::Log(format!("Native shift_ir error: {e}")));
            }
        }
        ActiveBackend::UrJtag(ref mut p) => {
            for dev in devices {
                let _ = send_cmd_sync(p, evt_tx, &format!("part {}", dev.index), 200, true);
                if dev.assigned_bsdl.is_some() {
                    let _ = send_cmd_sync(p, evt_tx, "instruction SAMPLE", 250, false);
                } else {
                    let _ = send_cmd_sync(p, evt_tx, "instruction BYPASS", 200, true);
                }
            }
            let _ = send_cmd_sync(p, evt_tx, "shift ir", 250, false);
        }
        ActiveBackend::None => {}
    }
}

fn verify_backend_still_live(
    backend: &mut ActiveBackend,
    evt_tx: &Sender<WorkerEvent>,
) -> bool {
    match backend {
        ActiveBackend::Native(ref nb) => nb
            .detect_chain()
            .map(|v| !v.is_empty())
            .unwrap_or(false),
        ActiveBackend::UrJtag(ref mut p) => {
            let detect_out = send_cmd_sync(p, evt_tx, "detect", 2500, true);
            !parse_detect_output(&detect_out).is_empty()
        }
        ActiveBackend::None => false,
    }
}

fn detect_and_apply_backend(
    backend: &mut ActiveBackend,
    evt_tx: &Sender<WorkerEvent>,
    desired: &BTreeMap<usize, SavedBsdlSpec>,
    devices: &mut Vec<DetectedDevice>,
    quiet_on_fail: bool,
) -> bool {
    let mut detected = match backend {
        ActiveBackend::Native(ref nb) => match nb.detect_chain() {
            Ok(pairs) => pairs
                .into_iter()
                .enumerate()
                .map(|(idx, (bin, hex))| DetectedDevice {
                    index: idx,
                    idcode_bin: bin,
                    idcode_hex: hex,
                    description: "Detected via Native ftd2xx".into(),
                    assigned_bsdl: None,
                    warning_msg: None,
                })
                .collect::<Vec<_>>(),
            Err(e) => {
                if !quiet_on_fail {
                    let _ = evt_tx.send(WorkerEvent::Log(format!("Native detect error: {e}")));
                }
                return false;
            }
        },
        ActiveBackend::UrJtag(ref mut p) => {
            let detect_out = send_cmd_sync(p, evt_tx, "detect", 3500, quiet_on_fail);
            parse_detect_output(&detect_out)
        }
        ActiveBackend::None => return false,
    };

    if detected.is_empty() {
        return false;
    }

    if quiet_on_fail {
        let _ = evt_tx.send(WorkerEvent::Log(format!(
            "Chain live! Detected {} device(s).",
            detected.len()
        )));
    }

    for (&part_idx, spec) in desired {
        if let Some(dev) = detected.iter_mut().find(|d| d.index == part_idx) {
            if let ActiveBackend::UrJtag(ref mut p) = backend {
                configure_part_in_urjtag(p, part_idx, &spec.parsed, evt_tx);
            }
            apply_spec_to_device(dev, spec, evt_tx);
        } else {
            let _ = evt_tx.send(WorkerEvent::Log(format!(
                "Warning: Assigned BSDL for DEV{part_idx}, but chain only detected {} device(s).",
                detected.len()
            )));
        }
    }

    *devices = detected;
    let _ = evt_tx.send(WorkerEvent::ChainUpdated(devices.clone()));
    true
}

fn parse_detect_output(lines: &[String]) -> Vec<DetectedDevice> {
    let mut devices = Vec::new();
    let id_re = Regex::new(r"Device Id:\s*([01]{32})").unwrap();

    for line in lines {
        if let Some(cap) = id_re.captures(line) {
            let bin = cap[1].to_string();
            if bin == "00000000000000000000000000000000"
                || bin == "11111111111111111111111111111111"
                || !bin.ends_with('1')
            {
                continue;
            }
            let hex = u32::from_str_radix(&bin, 2)
                .map(|v| format!("0x{v:08X}"))
                .unwrap_or_else(|_| "0x????????".into());
            let idx = devices.len();
            devices.push(DetectedDevice {
                index: idx,
                idcode_bin: bin,
                idcode_hex: hex,
                description: String::new(),
                assigned_bsdl: None,
                warning_msg: None,
            });
        } else if let Some(last) = devices.last_mut() {
            let t = line.trim();
            if t.starts_with("Manufacturer:") || t.starts_with("Part:") || t.starts_with("Stepping:")
            {
                if !last.description.is_empty() {
                    last.description.push_str(" | ");
                }
                last.description.push_str(t);
            }
        }
    }
    devices
}

fn process_pty_bytes(raw_buf: &mut Vec<u8>, chunk: &[u8], line_tx: &Sender<String>) {
    raw_buf.extend_from_slice(chunk);
    let text = String::from_utf8_lossy(raw_buf).into_owned();
    let mut out = String::with_capacity(text.len());
    let mut consumed_until = text.len();
    let mut iter = text.char_indices().peekable();
    let mut last_ch: Option<char> = None;

    while let Some((idx, c)) = iter.next() {
        if c == '\x1b' {
            match iter.peek().copied() {
                Some((_, '[')) => {
                    iter.next();
                    let mut found_end = false;
                    let mut final_ch = '\0';
                    let mut params = String::new();
                    while let Some((_, nc)) = iter.next() {
                        if ('@'..='~').contains(&nc) {
                            found_end = true;
                            final_ch = nc;
                            break;
                        }
                        params.push(nc);
                    }
                    if !found_end {
                        consumed_until = idx;
                        break;
                    }
                    if final_ch == 'H' || final_ch == 'f' || final_ch == 'E' || final_ch == 'G' {
                        out.push('\n');
                        last_ch = None;
                    } else if final_ch == 'C' {
                        let n = params.trim().parse::<usize>().unwrap_or(1).clamp(1, 32);
                        for _ in 0..n {
                            out.push(' ');
                        }
                        last_ch = Some(' ');
                    } else if final_ch == 'b' {
                        if let Some(lc) = last_ch {
                            let n = params.trim().parse::<usize>().unwrap_or(1).clamp(1, 4096);
                            for _ in 0..n {
                                out.push(lc);
                            }
                        }
                    }
                }
                Some((_, ']')) => {
                    iter.next();
                    let mut found_end = false;
                    while let Some((_, nc)) = iter.next() {
                        if nc == '\x07' {
                            found_end = true;
                            break;
                        }
                        if nc == '\x1b' && iter.peek().map(|p| p.1) == Some('\\') {
                            iter.next();
                            found_end = true;
                            break;
                        }
                    }
                    if !found_end {
                        consumed_until = idx;
                        break;
                    }
                }
                Some(_) => {
                    let _ = iter.next();
                }
                None => {
                    consumed_until = idx;
                    break;
                }
            }
        } else if c == '\r' {
            out.push('\n');
            last_ch = None;
        } else {
            out.push(c);
            last_ch = if c == '\n' { None } else { Some(c) };
        }
    }

    if consumed_until >= raw_buf.len() {
        raw_buf.clear();
    } else {
        raw_buf.drain(..consumed_until);
    }

    if let Some(last_nl) = out.rfind('\n') {
        for seg in out[..last_nl].split('\n') {
            let trimmed = seg.trim();
            if !trimmed.is_empty() {
                let _ = line_tx.send(trimmed.to_string());
            }
        }
        let leftover = &out[last_nl + 1..];
        if !leftover.is_empty() {
            let mut rem = leftover.as_bytes().to_vec();
            rem.extend_from_slice(raw_buf);
            *raw_buf = rem;
        }
    } else if !out.is_empty() {
        let mut rem = out.as_bytes().to_vec();
        rem.extend_from_slice(raw_buf);
        *raw_buf = rem;
    }
}

fn launch_jtag_process() -> Result<JtagProc, String> {
    let exe_path = std::env::current_exe().map_err(|e| e.to_string())?;
    let base_dir = exe_path.parent().ok_or("Missing exe parent dir")?;
    let urjtag_dir = base_dir.join("urjtag-0.10");
    let urjtag_fallback = base_dir.join("urjtag");
    let active_dir = if urjtag_dir.exists() {
        urjtag_dir
    } else {
        urjtag_fallback
    };
    let jtag_exe = active_dir.join("jtag.exe");

    if !jtag_exe.exists() {
        return Err(format!("Could not find {}", jtag_exe.display()));
    }

    let pty_system = native_pty_system();
    let pair = pty_system
        .openpty(PtySize {
            rows: 64,
            cols: 8192,
            pixel_width: 0,
            pixel_height: 0,
        })
        .map_err(|e| format!("Failed to open 8192-col PTY: {e}"))?;

    let mut cmd = CommandBuilder::new(&jtag_exe);
    cmd.cwd(&active_dir);
    cmd.env("URJTAG_DATA_DIR", active_dir.join("data"));

    let child = pair
        .slave
        .spawn_command(cmd)
        .map_err(|e| format!("Failed to spawn jtag.exe in PTY: {e}"))?;
    drop(pair.slave);

    let mut reader = pair
        .master
        .try_clone_reader()
        .map_err(|e| format!("Failed to clone PTY reader: {e}"))?;
    let writer = pair
        .master
        .take_writer()
        .map_err(|e| format!("Failed to take PTY writer: {e}"))?;

    let (line_tx, line_rx) = crossbeam_channel::unbounded::<String>();

    thread::spawn(move || {
        let mut buf = [0u8; 4096];
        let mut raw_pending: Vec<u8> = Vec::new();
        loop {
            match reader.read(&mut buf) {
                Ok(0) | Err(_) => break,
                Ok(n) => process_pty_bytes(&mut raw_pending, &buf[..n], &line_tx),
            }
        }
    });

    Ok(JtagProc {
        child,
        _master: pair.master,
        writer: Box::new(writer),
        line_rx,
    })
}

fn resync_jtag_pty(p: &mut JtagProc) {
    thread::sleep(Duration::from_millis(60));
    while p.line_rx.try_recv().is_ok() {}
    let _ = write!(p.writer, "endian\r\n");
    let _ = p.writer.flush();
    let deadline = Instant::now() + Duration::from_millis(300);
    while Instant::now() < deadline {
        if let Ok(line) = p.line_rx.recv_timeout(Duration::from_millis(5)) {
            let compact: String = line
                .to_lowercase()
                .chars()
                .filter(|c| !c.is_whitespace())
                .collect();
            if compact.contains("endianessforexternalfiles:")
                || compact.contains("endiannessforexternalfiles:")
            {
                break;
            }
        }
    }
    while p.line_rx.try_recv().is_ok() {}
}

fn send_cmd_sync(
    p: &mut JtagProc,
    evt_tx: &Sender<WorkerEvent>,
    cmd: &str,
    max_wait_ms: u64,
    quiet_log: bool,
) -> Vec<String> {
    send_cmd_sync_status(p, evt_tx, cmd, max_wait_ms, quiet_log).0
}

fn send_cmd_sync_status(
    p: &mut JtagProc,
    evt_tx: &Sender<WorkerEvent>,
    cmd: &str,
    max_wait_ms: u64,
    quiet_log: bool,
) -> (Vec<String>, bool) {
    while p.line_rx.try_recv().is_ok() {}

    if !quiet_log {
        let _ = evt_tx.send(WorkerEvent::Log(format!("> {cmd}")));
    }
    let _ = write!(p.writer, "{cmd}\r\nendian\r\n");
    let _ = p.writer.flush();

    let mut collected = Vec::new();
    let mut done = false;
    let deadline = Instant::now() + Duration::from_millis(max_wait_ms);
    while Instant::now() < deadline {
        if let Ok(line) = p.line_rx.recv_timeout(Duration::from_millis(5)) {
            let no_prompt = line
                .trim()
                .trim_start_matches("jtag>")
                .trim_end_matches("jtag>")
                .trim();
            let compact: String = no_prompt
                .to_lowercase()
                .chars()
                .filter(|c| !c.is_whitespace())
                .collect();
            if compact.contains("endianessforexternalfiles:")
                || compact.contains("endiannessforexternalfiles:")
            {
                done = true;
                break;
            }
            if no_prompt == cmd || no_prompt == "endian" || no_prompt.is_empty() {
                continue;
            }
            if !quiet_log {
                let _ = evt_tx.send(WorkerEvent::Log(line.clone()));
            }
            collected.push(line);
        }
    }
    (collected, done)
}
'@ | Set-Content -Encoding UTF8 "openwave\src\urjtag.rs"

@'
// OpenWave GUI v1.0
// Copyright (c) 2026 Istvan Nagy. Licensed under MIT.

#![windows_subsystem = "windows"]

mod blaster;
mod bsdl;
mod urjtag;

use bsdl::{generate_post_config_bsdl, BsdlToolVendor};
use eframe::egui;
use egui_plot::{HLine, Line, LineStyle, Plot, PlotBounds, PlotPoint, PlotPoints, VLine};
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;
use std::fs;
use std::path::PathBuf;
use urjtag::{ChainLinkState, DetectedDevice, SampleFrame, UrJtagHandle, WorkerCmd, WorkerEvent};

#[derive(Serialize, Deserialize, Clone)]
struct DeviceAssignmentProj {
    part_index: usize,
    bsdl_path: String,
    expected_idcode_hex: Option<String>,
}

fn default_window_seconds() -> f64 {
    10.0
}

#[derive(Serialize, Deserialize, Clone)]
struct OpenWaveProject {
    version: u32,
    cable: String,
    #[serde(default)]
    tck_mhz: f64,
    #[serde(default = "default_window_seconds")]
    window_seconds: f64,
    visible_rows: usize,
    only_active_pins: bool,
    filter_expr: String,
    assignments: Vec<DeviceAssignmentProj>,
}

struct PinTrack {
    part_idx: usize,
    cell_idx: usize,
    color_idx: usize,
    label: String,
}

#[derive(Default)]
struct BsdlToolState {
    open: bool,
    vendor: BsdlToolVendor,
    bsdl_path: Option<PathBuf>,
    pin_path: Option<PathBuf>,
    status_msg: String,
    is_error: bool,
}

struct OpenWaveApp {
    jtag: UrJtagHandle,
    adapter_connected: bool,
    adapter_summary: String,
    chain_state: ChainLinkState,
    chain_status_label: String,
    polling: bool,
    cable_name: String,
    tck_mhz: f64,
    devices: Vec<DetectedDevice>,
    pin_filter: String,
    only_active_pins: bool,
    show_console: bool,
    console_logs: Vec<String>,
    raw_cmd_input: String,
    visible_rows: usize,
    row_offset: usize,
    view_t_min: f64,
    view_t_max: f64,
    follow_tail: bool,
    drag_accum_px: f32,
    drag_started_in_plot: bool,
    cursor_time_sec: Option<f64>,
    maximized_on_start: bool,
    bsdl_tool: BsdlToolState,
}

fn track_color(idx: usize, is_dark: bool) -> egui::Color32 {
    const PALETTE: &[egui::Color32] = &[
        egui::Color32::from_rgb(100, 220, 255),
        egui::Color32::from_rgb(130, 240, 140),
        egui::Color32::from_rgb(255, 215, 90),
        egui::Color32::from_rgb(255, 145, 110),
        egui::Color32::from_rgb(185, 165, 255),
        egui::Color32::from_rgb(230, 234, 240),
        egui::Color32::from_rgb(255, 150, 220),
        egui::Color32::from_rgb(120, 240, 210),
    ];
    let c = PALETTE[idx % PALETTE.len()];
    if is_dark {
        c
    } else {
        egui::Color32::from_rgb(255 - c.r(), 255 - c.g(), 255 - c.b())
    }
}

fn zoom_window_fields(
    view_t_min: &mut f64,
    view_t_max: &mut f64,
    follow_tail: &mut bool,
    factor: f64,
    pivot_t: f64,
    earliest_t: f64,
    latest_t: f64,
) {
    let max_t = latest_t.max(earliest_t + 0.05);
    let total_span = (max_t - earliest_t).max(0.05);
    let old_span = (*view_t_max - *view_t_min).max(0.002);
    let new_span = (old_span * factor).clamp(0.002, total_span);
    let frac = ((pivot_t - *view_t_min) / old_span).clamp(0.0, 1.0);

    let mut new_min = pivot_t - frac * new_span;
    let mut new_max = new_min + new_span;

    if new_min < earliest_t {
        new_min = earliest_t;
        new_max = (earliest_t + new_span).min(max_t);
    }
    if new_max > max_t {
        new_max = max_t;
        new_min = (max_t - new_span).max(earliest_t);
    }

    *view_t_min = new_min;
    *view_t_max = new_max;
    *follow_tail = new_span >= total_span * 0.99;
}

impl OpenWaveApp {
    fn new(cc: &eframe::CreationContext<'_>) -> Self {
        cc.egui_ctx.options_mut(|o| o.zoom_with_keyboard = false);

        // Custom high-contrast dark theme; Light theme uses clean egui::Visuals::light()
        let mut dark = egui::Visuals::dark();
        let light_grey = egui::Color32::from_rgb(220, 224, 230);
        let mid_grey = egui::Color32::from_rgb(175, 180, 190);
        dark.override_text_color = Some(light_grey);
        dark.panel_fill = egui::Color32::from_rgb(8, 8, 10);
        dark.window_fill = egui::Color32::from_rgb(12, 12, 16);
        dark.extreme_bg_color = egui::Color32::BLACK;
        dark.faint_bg_color = egui::Color32::from_rgb(18, 18, 22);

        dark.widgets.noninteractive.bg_fill = egui::Color32::from_rgb(12, 12, 16);
        dark.widgets.noninteractive.fg_stroke = egui::Stroke::new(1.0, light_grey);
        dark.widgets.noninteractive.bg_stroke =
            egui::Stroke::new(1.0, egui::Color32::from_rgb(75, 80, 90));

        dark.widgets.inactive.bg_fill = egui::Color32::from_rgb(28, 30, 36);
        dark.widgets.inactive.fg_stroke = egui::Stroke::new(1.2, light_grey);
        dark.widgets.inactive.bg_stroke =
            egui::Stroke::new(1.0, egui::Color32::from_rgb(95, 100, 112));

        dark.widgets.hovered.bg_fill = egui::Color32::from_rgb(48, 52, 62);
        dark.widgets.hovered.fg_stroke = egui::Stroke::new(1.4, egui::Color32::WHITE);
        dark.widgets.hovered.bg_stroke = egui::Stroke::new(1.2, mid_grey);

        dark.widgets.active.bg_fill = egui::Color32::from_rgb(68, 74, 88);
        dark.widgets.active.fg_stroke = egui::Stroke::new(1.5, egui::Color32::WHITE);
        dark.widgets.active.bg_stroke = egui::Stroke::new(1.2, light_grey);

        cc.egui_ctx.set_visuals_of(egui::Theme::Dark, dark);

        Self {
            jtag: UrJtagHandle::spawn(),
            adapter_connected: false,
            adapter_summary: "Dongle: Idle (Click 'Detect Chain' or 'Load Project...')".into(),
            chain_state: ChainLinkState::Idle,
            chain_status_label: "Chain: Idle".into(),
            polling: false,
            cable_name: "usbblaster (Native)".to_string(),
            tck_mhz: 0.0,
            devices: Vec::new(),
            pin_filter: String::new(),
            only_active_pins: false,
            show_console: false,
            console_logs: vec![
                "OpenWave ready (SAMPLE/PRELOAD Read-Only Mode). Sitting idle.".into(),
            ],
            raw_cmd_input: String::new(),
            visible_rows: 32,
            row_offset: 0,
            view_t_min: 0.0,
            view_t_max: 10.0,
            follow_tail: true,
            drag_accum_px: 0.0,
            drag_started_in_plot: false,
            cursor_time_sec: None,
            maximized_on_start: false,
            bsdl_tool: BsdlToolState::default(),
        }
    }

    fn drain_events(&mut self) {
        while let Ok(evt) = self.jtag.evt_rx.try_recv() {
            match evt {
                WorkerEvent::Log(msg) => {
                    self.console_logs.push(msg);
                    if self.console_logs.len() > 400 {
                        self.console_logs.remove(0);
                    }
                }
                WorkerEvent::AdapterStatus { connected, summary } => {
                    self.adapter_connected = connected;
                    self.adapter_summary = summary;
                }
                WorkerEvent::ChainStatus { state, label } => {
                    self.chain_state = state;
                    self.chain_status_label = label;
                    if state == ChainLinkState::Idle {
                        self.polling = false;
                    }
                }
                WorkerEvent::ChainUpdated(devs) => {
                    self.devices = devs;
                }
            }
        }
    }

    fn save_project_dialog(&mut self) {
        if let Some(path) = rfd::FileDialog::new()
            .add_filter("OpenWave Project", &["owproj", "json"])
            .set_file_name("chain_setup.owproj")
            .save_file()
        {
            let assignments: Vec<DeviceAssignmentProj> = self
                .devices
                .iter()
                .filter_map(|d| {
                    d.assigned_bsdl.as_ref().map(|b| DeviceAssignmentProj {
                        part_index: d.index,
                        bsdl_path: b.file_path.clone(),
                        expected_idcode_hex: if d.idcode_hex.starts_with("0x") {
                            Some(d.idcode_hex.clone())
                        } else {
                            None
                        },
                    })
                })
                .collect();

            let proj = OpenWaveProject {
                version: 3,
                cable: self.cable_name.clone(),
                tck_mhz: self.tck_mhz,
                window_seconds: (self.view_t_max - self.view_t_min).max(0.1),
                visible_rows: self.visible_rows,
                only_active_pins: self.only_active_pins,
                filter_expr: self.pin_filter.clone(),
                assignments,
            };

            match serde_json::to_string_pretty(&proj) {
                Ok(json) => match fs::write(&path, json) {
                    Ok(_) => self
                        .console_logs
                        .push(format!("Saved project to {}", path.display())),
                    Err(e) => self
                        .console_logs
                        .push(format!("Error saving project: {e}")),
                },
                Err(e) => self
                    .console_logs
                    .push(format!("Error serializing project: {e}")),
            }
        }
    }

    fn load_project_dialog(&mut self) {
        if let Some(path) = rfd::FileDialog::new()
            .add_filter("OpenWave Project", &["owproj", "json"])
            .pick_file()
        {
            match fs::read_to_string(&path) {
                Ok(raw) => match serde_json::from_str::<OpenWaveProject>(&raw) {
                    Ok(proj) => {
                        self.console_logs
                            .push(format!("Loaded project from {}", path.display()));
                        self.cable_name = if proj.cable == "usbblaster" {
                            "usbblaster (Native)".to_string()
                        } else {
                            proj.cable.clone()
                        };
                        self.tck_mhz = proj.tck_mhz;
                        self.visible_rows = proj.visible_rows.clamp(8, 128);
                        self.only_active_pins = proj.only_active_pins;
                        self.pin_filter = proj.filter_expr.clone();
                        self.cursor_time_sec = None;
                        self.polling = false;
                        self.view_t_min = 0.0;
                        self.view_t_max = proj.window_seconds.clamp(0.1, 600.0);
                        self.follow_tail = true;
                        if let Ok(mut buf) = self.jtag.samples.write() {
                            buf.clear();
                        }
                        let assignments: Vec<(usize, PathBuf, Option<String>)> = proj
                            .assignments
                            .into_iter()
                            .map(|a| {
                                (
                                    a.part_index,
                                    PathBuf::from(a.bsdl_path),
                                    a.expected_idcode_hex,
                                )
                            })
                            .collect();
                        let _ = self.jtag.cmd_tx.send(WorkerCmd::LoadProject {
                            cable: self.cable_name.clone(),
                            tck_mhz: self.tck_mhz,
                            assignments,
                        });
                    }
                    Err(e) => self
                        .console_logs
                        .push(format!("Invalid project file format: {e}")),
                },
                Err(e) => self
                    .console_logs
                    .push(format!("Failed to read project file: {e}")),
            }
        }
    }

    fn show_bsdl_tool_popup(&mut self, ctx: &egui::Context) {
        if !self.bsdl_tool.open {
            return;
        }
        let is_dark = ctx.style().visuals.dark_mode;
        let mut is_open = self.bsdl_tool.open;
        egui::Window::new("BSDLtool - Post-Configuration BSDL Generator")
            .open(&mut is_open)
            .collapsible(false)
            .resizable(false)
            .default_width(560.0)
            .show(ctx, |ui| {
                ui.label(
                    "Convert a generic pre-configuration BSDL file and a vendor pin report into a post-configuration BSDL with your design's signal names.",
                );
                ui.add_space(6.0);

                ui.horizontal(|ui| {
                    ui.strong("Vendor Format:");
                    if ui
                        .radio_value(
                            &mut self.bsdl_tool.vendor,
                            BsdlToolVendor::Altera,
                            "Altera (BSDL + .pin)",
                        )
                        .changed()
                    {
                        self.bsdl_tool.status_msg.clear();
                    }
                    if ui
                        .radio_value(
                            &mut self.bsdl_tool.vendor,
                            BsdlToolVendor::Xilinx,
                            "Xilinx (BSDL + .csv / .pad)",
                        )
                        .changed()
                    {
                        self.bsdl_tool.status_msg.clear();
                    }
                });

                ui.add_space(6.0);

                let (pin_label, pin_empty, pin_btn, pin_exts): (&str, &str, &str, &[&str]) =
                    match self.bsdl_tool.vendor {
                        BsdlToolVendor::Altera => (
                            "Quartus .pin File:",
                            "No .pin file selected",
                            "Browse .pin...",
                            &["pin", "txt"],
                        ),
                        BsdlToolVendor::Xilinx => (
                            "Xilinx .csv / .pad:",
                            "No .csv / .pad file selected",
                            "Browse .csv/.pad...",
                            &["csv", "pad", "txt"],
                        ),
                    };

                egui::Grid::new("bsdl_tool_grid")
                    .num_columns(3)
                    .spacing([8.0, 8.0])
                    .show(ui, |ui| {
                        ui.strong("Pre-Config BSDL:");
                        let mut bsdl_display = self
                            .bsdl_tool
                            .bsdl_path
                            .as_ref()
                            .map(|p| p.display().to_string())
                            .unwrap_or_else(|| "No .bsd file selected".to_string());
                        ui.add(
                            egui::TextEdit::singleline(&mut bsdl_display)
                                .desired_width(300.0)
                                .interactive(false),
                        );
                        if ui.button("Browse BSDL...").clicked() {
                            if let Some(p) = rfd::FileDialog::new()
                                .add_filter("BSDL Files", &["bsd", "bsdl"])
                                .pick_file()
                            {
                                self.bsdl_tool.bsdl_path = Some(p);
                                self.bsdl_tool.status_msg.clear();
                            }
                        }
                        ui.end_row();

                        ui.strong(pin_label);
                        let mut pin_display = self
                            .bsdl_tool
                            .pin_path
                            .as_ref()
                            .map(|p| p.display().to_string())
                            .unwrap_or_else(|| pin_empty.to_string());
                        ui.add(
                            egui::TextEdit::singleline(&mut pin_display)
                                .desired_width(300.0)
                                .interactive(false),
                        );
                        if ui.button(pin_btn).clicked() {
                            if let Some(p) = rfd::FileDialog::new()
                                .add_filter("Pin / Pad Files", pin_exts)
                                .pick_file()
                            {
                                self.bsdl_tool.pin_path = Some(p);
                                self.bsdl_tool.status_msg.clear();
                            }
                        }
                        ui.end_row();
                    });

                ui.add_space(10.0);
                let ready =
                    self.bsdl_tool.bsdl_path.is_some() && self.bsdl_tool.pin_path.is_some();

                ui.horizontal(|ui| {
                    if ui
                        .add_enabled(ready, egui::Button::new("Generate Post-Config BSDL..."))
                        .clicked()
                    {
                        if let (Some(ref bsd_in), Some(ref pin_in)) =
                            (&self.bsdl_tool.bsdl_path, &self.bsdl_tool.pin_path)
                        {
                            let default_name = bsd_in
                                .file_stem()
                                .and_then(|s| s.to_str())
                                .map(|s| format!("{s}_post_config.bsd"))
                                .unwrap_or_else(|| "post_config.bsd".to_string());

                            if let Some(out_path) = rfd::FileDialog::new()
                                .add_filter("BSDL Files", &["bsd", "bsdl"])
                                .set_file_name(&default_name)
                                .save_file()
                            {
                                match generate_post_config_bsdl(
                                    self.bsdl_tool.vendor,
                                    bsd_in,
                                    pin_in,
                                    &out_path,
                                ) {
                                    Ok(count) => {
                                        let msg = format!(
                                            "Success: Renamed {count} pins -> {}",
                                            out_path.display()
                                        );
                                        self.bsdl_tool.is_error = false;
                                        self.bsdl_tool.status_msg = msg.clone();
                                        self.console_logs.push(format!("BSDLtool: {msg}"));
                                    }
                                    Err(err) => {
                                        self.bsdl_tool.is_error = true;
                                        self.bsdl_tool.status_msg = err.clone();
                                        self.console_logs.push(format!("BSDLtool Error: {err}"));
                                    }
                                }
                            }
                        }
                    }
                });

                if !self.bsdl_tool.status_msg.is_empty() {
                    ui.add_space(6.0);
                    let color = if self.bsdl_tool.is_error {
                        if is_dark {
                            egui::Color32::from_rgb(235, 90, 90)
                        } else {
                            egui::Color32::from_rgb(190, 30, 30)
                        }
                    } else if is_dark {
                        egui::Color32::from_rgb(80, 210, 120)
                    } else {
                        egui::Color32::from_rgb(15, 130, 50)
                    };
                    ui.colored_label(color, &self.bsdl_tool.status_msg);
                }
            });
        self.bsdl_tool.open = is_open;
    }
}

fn matches_filter_expr(label: &str, expr: &str) -> bool {
    let trimmed = expr.trim();
    if trimmed.is_empty() {
        return true;
    }
    let label_up = label.to_uppercase();
    for term in trimmed.split("OR") {
        let pat = term.trim().to_uppercase();
        if pat.is_empty() {
            continue;
        }
        let wildcard_pat = if pat.contains('*') || pat.contains('?') {
            pat
        } else {
            format!("*{pat}*")
        };
        if wildcard_match(&wildcard_pat, &label_up) {
            return true;
        }
    }
    false
}

fn wildcard_match(pattern: &str, text: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let t: Vec<char> = text.chars().collect();
    let (mut pi, mut ti) = (0usize, 0usize);
    let (mut star_idx, mut match_idx) = (None, 0usize);

    while ti < t.len() {
        if pi < p.len() && (p[pi] == '?' || p[pi] == t[ti]) {
            pi += 1;
            ti += 1;
        } else if pi < p.len() && p[pi] == '*' {
            star_idx = Some(pi);
            match_idx = ti;
            pi += 1;
        } else if let Some(s_idx) = star_idx {
            pi = s_idx + 1;
            match_idx += 1;
            ti = match_idx;
        } else {
            return false;
        }
    }
    while pi < p.len() && p[pi] == '*' {
        pi += 1;
    }
    pi == p.len()
}

fn sample_state_at_time(
    buf: &VecDeque<SampleFrame>,
    part_idx: usize,
    cell_idx: usize,
    target_t: f64,
) -> Option<u8> {
    if buf.is_empty() {
        return None;
    }
    let idx = buf.partition_point(|f| f.timestamp_sec <= target_t);
    let sample_idx = if idx == 0 { 0 } else { idx - 1 };
    buf.get(sample_idx)
        .and_then(|f| f.part_bits.get(&part_idx))
        .and_then(|bits| bits.get(cell_idx).copied())
}

fn build_glitch_preserving_points(
    buf: &VecDeque<SampleFrame>,
    part_idx: usize,
    cell_idx: usize,
    base_y: f64,
    t_min: f64,
    t_max: f64,
    pixel_bins: usize,
) -> Vec<[f64; 2]> {
    let bins = pixel_bins.max(200);
    let span = (t_max - t_min).max(1e-6);
    let bin_width = span / (bins as f64);

    let start_idx = buf.partition_point(|f| f.timestamp_sec < t_min);
    let walk_from = start_idx.saturating_sub(1);

    let mut pts: Vec<[f64; 2]> = Vec::with_capacity(bins * 4);
    let mut prev_y: Option<f64> = None;

    let mut cur_bin: Option<usize> = None;
    let mut bin_t = t_min;
    let mut bin_first = 0u8;
    let mut bin_min = 1u8;
    let mut bin_max = 0u8;
    let mut bin_last = 0u8;

    let flush_bin = |pts: &mut Vec<[f64; 2]>,
                     prev_y: &mut Option<f64>,
                     t: f64,
                     first: u8,
                     min_v: u8,
                     max_v: u8,
                     last: u8| {
        let emit_level = |pts: &mut Vec<[f64; 2]>, prev_y: &mut Option<f64>, ts: f64, bit: u8| {
            let y = base_y + (bit as f64) * 0.72;
            if let Some(py) = *prev_y {
                if (py - y).abs() > 1e-6 {
                    pts.push([ts, py]);
                    pts.push([ts, y]);
                } else {
                    pts.push([ts, y]);
                }
            } else {
                pts.push([ts, y]);
            }
            *prev_y = Some(y);
        };

        emit_level(pts, prev_y, t, first);
        if min_v != max_v {
            if first == 1 {
                emit_level(pts, prev_y, t, min_v);
                emit_level(pts, prev_y, t, max_v);
            } else {
                emit_level(pts, prev_y, t, max_v);
                emit_level(pts, prev_y, t, min_v);
            }
            if last != min_v && last != max_v {
                emit_level(pts, prev_y, t, last);
            } else if (first == 1 && last == 0) || (first == 0 && last == 1) {
                emit_level(pts, prev_y, t, last);
            }
        }
    };

    for frame in buf.iter().skip(walk_from) {
        let t = frame.timestamp_sec;
        if t > t_max {
            if cur_bin.take().is_some() {
                flush_bin(
                    &mut pts,
                    &mut prev_y,
                    bin_t,
                    bin_first,
                    bin_min,
                    bin_max,
                    bin_last,
                );
            }
            if let Some(py) = prev_y {
                pts.push([t_max, py]);
            }
            break;
        }

        let Some(bits) = frame.part_bits.get(&part_idx) else {
            continue;
        };
        if cell_idx >= bits.len() {
            continue;
        }
        let bit = bits[cell_idx];

        let b_idx = if t <= t_min {
            0
        } else {
            ((t - t_min) / bin_width) as usize
        };

        match cur_bin {
            Some(active_b) if active_b == b_idx => {
                if bit < bin_min {
                    bin_min = bit;
                }
                if bit > bin_max {
                    bin_max = bit;
                }
                bin_last = bit;
            }
            Some(_) => {
                flush_bin(
                    &mut pts,
                    &mut prev_y,
                    bin_t,
                    bin_first,
                    bin_min,
                    bin_max,
                    bin_last,
                );
                cur_bin = Some(b_idx);
                bin_t = t.max(t_min);
                bin_first = bit;
                bin_min = bit;
                bin_max = bit;
                bin_last = bit;
            }
            None => {
                cur_bin = Some(b_idx);
                bin_t = t.max(t_min);
                bin_first = bit;
                bin_min = bit;
                bin_max = bit;
                bin_last = bit;
            }
        }
    }

    if cur_bin.is_some() {
        flush_bin(
            &mut pts,
            &mut prev_y,
            bin_t,
            bin_first,
            bin_min,
            bin_max,
            bin_last,
        );
        if let (Some(py), Some(last_frame)) = (prev_y, buf.back()) {
            pts.push([last_frame.timestamp_sec.min(t_max), py]);
        }
    }

    pts
}

impl eframe::App for OpenWaveApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if !self.maximized_on_start {
            self.maximized_on_start = true;
            ctx.send_viewport_cmd(egui::ViewportCommand::Maximized(true));
        }

        self.drain_events();
        if self.polling || self.chain_state == ChainLinkState::Broken {
            ctx.request_repaint_after(std::time::Duration::from_millis(33));
        }

        let is_dark = ctx.style().visuals.dark_mode;
        let has_assigned_bsdl = self.devices.iter().any(|d| d.assigned_bsdl.is_some());

        let (earliest_t, latest_t) = {
            if let Ok(buf) = self.jtag.samples.read() {
                if let (Some(f), Some(l)) = (buf.front(), buf.back()) {
                    (f.timestamp_sec, l.timestamp_sec)
                } else {
                    (0.0, 0.0)
                }
            } else {
                (0.0, 0.0)
            }
        };

        egui::TopBottomPanel::top("toolbar").show(ctx, |ui| {
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    ui.heading("OpenWave");
                    ui.colored_label(
                        if is_dark {
                            egui::Color32::from_rgb(185, 190, 200)
                        } else {
                            egui::Color32::from_rgb(80, 85, 95)
                        },
                        "GUI by Istvan Nagy, underlying drivers by URJTAG project",
                    );
                });

                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.colored_label(
                        if is_dark {
                            egui::Color32::from_rgb(100, 225, 140)
                        } else {
                            egui::Color32::from_rgb(15, 130, 50)
                        },
                        "SAMPLE/PRELOAD (Read-Only)",
                    );
                    ui.separator();
                    let (status_color, status_text) = match self.chain_state {
                        ChainLinkState::Idle => (
                            if is_dark {
                                egui::Color32::from_rgb(195, 200, 210)
                            } else {
                                egui::Color32::from_rgb(85, 90, 100)
                            },
                            self.chain_status_label.as_str(),
                        ),
                        ChainLinkState::Broken => (
                            if is_dark {
                                egui::Color32::from_rgb(255, 115, 85)
                            } else {
                                egui::Color32::from_rgb(195, 35, 20)
                            },
                            self.chain_status_label.as_str(),
                        ),
                        ChainLinkState::Live => (
                            if is_dark {
                                egui::Color32::from_rgb(90, 235, 140)
                            } else {
                                egui::Color32::from_rgb(15, 130, 50)
                            },
                            self.chain_status_label.as_str(),
                        ),
                    };
                    ui.label(egui::RichText::new(status_text).strong().color(status_color));
                });
            });

            ui.separator();

            ui.horizontal(|ui| {
                if ui.button("Load Project...").clicked() {
                    self.load_project_dialog();
                }
                if ui.button("Save Project...").clicked() {
                    self.save_project_dialog();
                }

                ui.separator();

                if ui.button("BSDLtool").clicked() {
                    self.bsdl_tool.open = !self.bsdl_tool.open;
                }

                ui.separator();

                ui.label("Cable:");
                egui::ComboBox::from_id_salt("cable_combo")
                    .selected_text(&self.cable_name)
                    .show_ui(ui, |ui| {
                        ui.selectable_value(
                            &mut self.cable_name,
                            "usbblaster (Native)".into(),
                            "usbblaster (Native ftd2xx)",
                        );
                        ui.selectable_value(
                            &mut self.cable_name,
                            "usbblaster (UrJTAG)".into(),
                            "usbblaster (UrJTAG)",
                        );
                        ui.selectable_value(
                            &mut self.cable_name,
                            "xpc_ext".into(),
                            "xpc_ext (Xilinx Platform Cable)",
                        );
                        ui.selectable_value(&mut self.cable_name, "ft2232".into(), "ft2232");
                        ui.selectable_value(&mut self.cable_name, "jlink".into(), "jlink");
                    });

                ui.label("TCK:");
                let tck_label = if self.tck_mhz <= 0.0 {
                    "Default".to_string()
                } else {
                    format!("{:.1} MHz", self.tck_mhz)
                };
                egui::ComboBox::from_id_salt("tck_combo")
                    .selected_text(tck_label)
                    .width(82.0)
                    .show_ui(ui, |ui| {
                        ui.selectable_value(&mut self.tck_mhz, 0.0, "Default");
                        ui.selectable_value(&mut self.tck_mhz, 12.0, "12.0 MHz");
                        ui.selectable_value(&mut self.tck_mhz, 6.0, "6.0 MHz");
                        ui.selectable_value(&mut self.tck_mhz, 3.0, "3.0 MHz");
                        ui.selectable_value(&mut self.tck_mhz, 1.5, "1.5 MHz");
                        ui.selectable_value(&mut self.tck_mhz, 1.0, "1.0 MHz");
                        ui.selectable_value(&mut self.tck_mhz, 0.5, "0.5 MHz");
                    });

                if ui.button("Detect Chain").clicked() {
                    self.polling = false;
                    let _ = self.jtag.cmd_tx.send(WorkerCmd::DetectChain {
                        cable: self.cable_name.clone(),
                        tck_mhz: self.tck_mhz,
                    });
                }

                if (self.adapter_connected || self.chain_state == ChainLinkState::Broken)
                    && ui.button("Disconnect").clicked()
                {
                    let _ = self.jtag.cmd_tx.send(WorkerCmd::Disconnect);
                }

                ui.separator();

                ui.add_enabled_ui(has_assigned_bsdl, |ui| {
                    let play_label = if self.polling { "Pause" } else { "Play" };
                    if ui.button(play_label).clicked() {
                        self.polling = !self.polling;
                        if self.polling {
                            self.follow_tail = true;
                        }
                        let _ = self.jtag.cmd_tx.send(WorkerCmd::SetPolling {
                            active: self.polling,
                            cable: self.cable_name.clone(),
                            tck_mhz: self.tck_mhz,
                        });
                    }
                });

                if let Ok(st) = self.jtag.stats.read() {
                    if st.total_scans > 0 {
                        ui.monospace(format!(
                            "Auto Scan: {:.1} Hz ({:.1} ms/scan)",
                            st.scans_per_sec, st.last_scan_ms
                        ));
                    } else if self.polling && self.chain_state == ChainLinkState::Broken {
                        ui.colored_label(
                            if is_dark {
                                egui::Color32::from_rgb(255, 200, 80)
                            } else {
                                egui::Color32::from_rgb(180, 100, 0)
                            },
                            "Armed (Waiting for power...)",
                        );
                    } else {
                        ui.monospace("Auto Scan: Ready");
                    }
                }

                if ui.button("Clear").clicked() {
                    self.cursor_time_sec = None;
                    self.view_t_min = 0.0;
                    self.view_t_max = 10.0;
                    self.follow_tail = true;
                    if let Ok(mut buf) = self.jtag.samples.write() {
                        buf.clear();
                    }
                    if let Ok(mut st) = self.jtag.stats.write() {
                        *st = Default::default();
                    }
                }

                ui.separator();

                if ui.button("Zoom +").clicked() {
                    let center = match self.cursor_time_sec {
                        Some(ct) if ct >= self.view_t_min && ct <= self.view_t_max => ct,
                        _ => 0.5 * (self.view_t_min + self.view_t_max),
                    };
                    zoom_window_fields(
                        &mut self.view_t_min,
                        &mut self.view_t_max,
                        &mut self.follow_tail,
                        0.5,
                        center,
                        earliest_t,
                        latest_t,
                    );
                }
                if ui.button("Zoom -").clicked() {
                    let center = match self.cursor_time_sec {
                        Some(ct) if ct >= self.view_t_min && ct <= self.view_t_max => ct,
                        _ => 0.5 * (self.view_t_min + self.view_t_max),
                    };
                    zoom_window_fields(
                        &mut self.view_t_min,
                        &mut self.view_t_max,
                        &mut self.follow_tail,
                        2.0,
                        center,
                        earliest_t,
                        latest_t,
                    );
                }
                if ui.button("Fit All").clicked() {
                    self.view_t_min = earliest_t;
                    self.view_t_max = latest_t.max(earliest_t + 0.05);
                    self.follow_tail = true;
                }
            });

            ui.horizontal(|ui| {
                ui.label("Net Filter (wildcards & OR):");
                ui.add(
                    egui::TextEdit::singleline(&mut self.pin_filter)
                        .desired_width(220.0)
                        .hint_text("e.g. PG_* OR PEN_* or *RST*"),
                );
                if !self.pin_filter.is_empty() && ui.button("x").clicked() {
                    self.pin_filter.clear();
                }

                ui.separator();
                ui.checkbox(&mut self.only_active_pins, "Toggling Pins Only");
                ui.separator();
                ui.add(egui::Slider::new(&mut self.visible_rows, 8..=128).text("Rows"));
                ui.separator();

                if let Some(ct) = self.cursor_time_sec {
                    ui.colored_label(
                        if is_dark {
                            egui::Color32::from_rgb(255, 220, 80)
                        } else {
                            egui::Color32::from_rgb(175, 110, 0)
                        },
                        format!("Cursor: {:.6} s ({:.2} ms)", ct, ct * 1000.0),
                    );
                    if ui.small_button("Clear Cursor").clicked() {
                        self.cursor_time_sec = None;
                    }
                } else {
                    ui.colored_label(
                        if is_dark {
                            egui::Color32::from_rgb(185, 190, 200)
                        } else {
                            egui::Color32::from_rgb(80, 85, 95)
                        },
                        "Cursor: Click waveform (Ctrl+Scroll = H-Zoom, Drag = H-Pan)",
                    );
                }

                ui.separator();
                ui.toggle_value(&mut self.show_console, "Console");
            });

            ui.separator();

            ui.horizontal_wrapped(|ui| {
                let dongle_color = if self.adapter_connected {
                    if is_dark {
                        egui::Color32::from_rgb(120, 220, 255)
                    } else {
                        egui::Color32::from_rgb(0, 70, 175)
                    }
                } else if is_dark {
                    egui::Color32::from_rgb(195, 200, 210)
                } else {
                    egui::Color32::from_rgb(70, 75, 85)
                };
                ui.strong("[HARDWARE CHAIN:]");
                ui.colored_label(dongle_color, &self.adapter_summary);

                if !self.devices.is_empty() {
                    ui.separator();
                    for dev in &self.devices {
                        let id_clean = dev.idcode_hex.trim_start_matches("0x");
                        let bsdl_label = dev
                            .assigned_bsdl
                            .as_ref()
                            .map(|b| b.file_name.as_str())
                            .unwrap_or("none (BYPASS)");

                        ui.monospace(format!(
                            "DEV{} - IDCODE {} BSDL file {}",
                            dev.index, id_clean, bsdl_label
                        ));

                        if ui.small_button("Assign BSDL...").clicked() {
                            if let Some(path) = rfd::FileDialog::new()
                                .add_filter("BSDL Files", &["bsd", "bsdl"])
                                .pick_file()
                            {
                                let _ = self.jtag.cmd_tx.send(WorkerCmd::AssignBsdl {
                                    part_idx: dev.index,
                                    path,
                                    expected_idcode_hex: None,
                                });
                            }
                        }

                        if let Some(ref warn) = dev.warning_msg {
                            ui.colored_label(
                                if is_dark {
                                    egui::Color32::from_rgb(255, 195, 75)
                                } else {
                                    egui::Color32::from_rgb(180, 100, 0)
                                },
                                format!("[! {warn}]"),
                            );
                        }

                        ui.separator();
                    }
                }
            });
        });

        if self.show_console {
            egui::TopBottomPanel::bottom("console_panel")
                .resizable(true)
                .default_height(130.0)
                .show(ctx, |ui| {
                    ui.horizontal(|ui| {
                        ui.strong("Console");
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.button("Send").clicked() && !self.raw_cmd_input.is_empty() {
                                let cmd = std::mem::take(&mut self.raw_cmd_input);
                                let _ = self.jtag.cmd_tx.send(WorkerCmd::RawCommand(cmd));
                            }
                            let resp = ui.add(
                                egui::TextEdit::singleline(&mut self.raw_cmd_input)
                                    .hint_text("Raw UrJTAG command (e.g. detect, dr, part 0)"),
                            );
                            if resp.lost_focus() && ui.input(|i| i.key_pressed(egui::Key::Enter)) {
                                let cmd = std::mem::take(&mut self.raw_cmd_input);
                                let _ = self.jtag.cmd_tx.send(WorkerCmd::RawCommand(cmd));
                            }
                        });
                    });
                    egui::ScrollArea::vertical()
                        .stick_to_bottom(true)
                        .show(ui, |ui| {
                            for line in &self.console_logs {
                                ui.monospace(line);
                            }
                        });
                });
        }

        egui::CentralPanel::default().show(ctx, |ui| {
            let panel_bg = ui.visuals().panel_fill;
            let mut all_tracks: Vec<PinTrack> = Vec::new();
            let mut next_pin_color: usize = 0;

            for dev in &self.devices {
                if let Some(ref bsd) = dev.assigned_bsdl {
                    for pin in &bsd.pins {
                        let pin_cid = next_pin_color;
                        next_pin_color += 1;

                        if let Some(in_cell) = pin.input_cell {
                            let label = format!(
                                "DEV{}:pin-{}:{}_i",
                                dev.index, pin.pin_number, pin.port_name
                            );
                            if matches_filter_expr(&label, &self.pin_filter) {
                                all_tracks.push(PinTrack {
                                    part_idx: dev.index,
                                    cell_idx: in_cell,
                                    color_idx: pin_cid,
                                    label,
                                });
                            }
                        }
                        if let Some(out_cell) = pin.output_cell {
                            if Some(out_cell) != pin.input_cell {
                                let label = format!(
                                    "DEV{}:pin-{}:{}_o",
                                    dev.index, pin.pin_number, pin.port_name
                                );
                                if matches_filter_expr(&label, &self.pin_filter) {
                                    all_tracks.push(PinTrack {
                                        part_idx: dev.index,
                                        cell_idx: out_cell,
                                        color_idx: pin_cid,
                                        label,
                                    });
                                }
                            }
                        }
                    }
                }
            }

            if all_tracks.is_empty() {
                ui.centered_and_justified(|ui| {
                    if self.chain_state == ChainLinkState::Broken {
                        ui.heading("JTAG chain is broken - waiting for target power. Once detected, assign BSDL files (or Load Project...) and press Play.");
                    } else {
                        ui.heading("Idle - Click 'Detect Chain' or 'Load Project...', assign BSDL files to DEV0/DEV1..., then press Play.");
                    }
                });
                return;
            }

            let Ok(buf) = self.jtag.samples.read() else {
                return;
            };

            if self.only_active_pins && buf.len() > 1 {
                all_tracks.retain(|track| {
                    let mut first_val: Option<u8> = None;
                    for frame in buf.iter() {
                        if let Some(bits) = frame.part_bits.get(&track.part_idx) {
                            if track.cell_idx < bits.len() {
                                let v = bits[track.cell_idx];
                                match first_val {
                                    None => first_val = Some(v),
                                    Some(fv) if fv != v => return true,
                                    _ => {}
                                }
                            }
                        }
                    }
                    false
                });
            }

            let total_tracks = all_tracks.len();
            if total_tracks == 0 {
                ui.centered_and_justified(|ui| {
                    ui.label("No signals match current filter (or no pins toggled yet).");
                });
                return;
            }

            let max_offset = total_tracks.saturating_sub(self.visible_rows);
            if self.row_offset > max_offset {
                self.row_offset = max_offset;
            }

            let max_t = latest_t.max(earliest_t + 0.05);
            let total_span = (max_t - earliest_t).max(0.05);
            if self.polling && self.follow_tail {
                let cur_span = (self.view_t_max - self.view_t_min).max(0.05);
                if self.view_t_min <= earliest_t + 0.01 && cur_span >= total_span * 0.90 {
                    self.view_t_min = earliest_t;
                    self.view_t_max = max_t;
                } else {
                    self.view_t_max = max_t;
                    self.view_t_min = (max_t - cur_span).max(earliest_t);
                }
            } else if !buf.is_empty() {
                let cur_span = (self.view_t_max - self.view_t_min).clamp(0.002, total_span);
                self.view_t_min = self
                    .view_t_min
                    .clamp(earliest_t, (max_t - cur_span).max(earliest_t));
                self.view_t_max = (self.view_t_min + cur_span).min(max_t);
            }

            ui.horizontal(|ui| {
                ui.label(format!(
                    "Signals {}..{} of {}",
                    self.row_offset + 1,
                    (self.row_offset + self.visible_rows).min(total_tracks),
                    total_tracks
                ));
                if max_offset > 0 {
                    ui.add(
                        egui::Slider::new(&mut self.row_offset, 0..=max_offset)
                            .text("Scroll Signals"),
                    );
                }

                if self.polling && self.chain_state == ChainLinkState::Broken {
                    ui.separator();
                    ui.colored_label(
                        if is_dark {
                            egui::Color32::from_rgb(255, 200, 80)
                        } else {
                            egui::Color32::from_rgb(180, 100, 0)
                        },
                        "JTAG chain is broken - armed & retrying until board power is applied...",
                    );
                }
            });

            let visible_slice =
                &all_tracks[self.row_offset..(self.row_offset + self.visible_rows).min(total_tracks)];

            let full_avail = ui.available_rect_before_wrap();
            let scrollbar_height = 22.0_f32;
            let main_rect = egui::Rect::from_min_max(
                full_avail.min,
                egui::pos2(
                    full_avail.max.x,
                    (full_avail.max.y - scrollbar_height).max(full_avail.min.y + 40.0),
                ),
            );
            let scrollbar_rect = egui::Rect::from_min_max(
                egui::pos2(full_avail.min.x, main_rect.max.y + 2.0),
                full_avail.max,
            );

            let label_width = 270.0_f32.min(main_rect.width() * 0.35);
            let label_rect =
                egui::Rect::from_min_size(main_rect.min, egui::vec2(label_width, main_rect.height()));
            let plot_rect = egui::Rect::from_min_max(
                egui::pos2(main_rect.min.x + label_width, main_rect.min.y),
                main_rect.max,
            );

            let _ = ui.allocate_rect(label_rect, egui::Sense::hover());

            let t_min = self.view_t_min;
            let t_max = self.view_t_max.max(t_min + 0.002);
            let y_top = 1.0;
            let y_bottom = -(visible_slice.len() as f64) * 1.45 - 0.5;
            let pixel_bins = (plot_rect.width() as usize).max(400);

            let base_grid_color = if is_dark {
                egui::Color32::from_rgb(78, 84, 96)
            } else {
                egui::Color32::from_rgb(140, 148, 160)
            };
            let high_guide_color = if is_dark {
                egui::Color32::from_rgb(30, 34, 42)
            } else {
                egui::Color32::from_rgb(220, 224, 232)
            };
            let cursor_color = if is_dark {
                egui::Color32::from_rgb(255, 220, 80)
            } else {
                egui::Color32::from_rgb(175, 110, 0)
            };

            let plot = Plot::new("full_chain_timing_diagram")
                .allow_drag(false)
                .allow_zoom(false)
                .allow_boxed_zoom(false)
                .allow_scroll(false)
                .show_axes([true, false])
                .show_grid([true, false])
                .include_x(t_min)
                .include_x(t_max)
                .include_y(y_top)
                .include_y(y_bottom);

            let plot_resp = ui
                .allocate_new_ui(egui::UiBuilder::new().max_rect(plot_rect), |plot_ui_parent| {
                    plot.show(plot_ui_parent, |plot_ui| {
                        plot_ui.set_plot_bounds(PlotBounds::from_min_max(
                            [t_min, y_bottom],
                            [t_max, y_top],
                        ));

                        if plot_ui.response().clicked() && self.drag_accum_px <= 4.0 {
                            if let Some(pos) = plot_ui.pointer_coordinate() {
                                self.cursor_time_sec = Some(pos.x.max(0.0));
                            }
                        }

                        for (vis_idx, track) in visible_slice.iter().enumerate() {
                            let base_y = -(vis_idx as f64) * 1.45;
                            let color = track_color(track.color_idx, is_dark);

                            plot_ui.hline(
                                HLine::new(base_y)
                                    .color(base_grid_color)
                                    .width(1.0)
                                    .style(LineStyle::Dashed { length: 6.0 }),
                            );
                            plot_ui.hline(
                                HLine::new(base_y + 0.72)
                                    .color(high_guide_color)
                                    .width(0.8),
                            );

                            let pts = build_glitch_preserving_points(
                                &buf,
                                track.part_idx,
                                track.cell_idx,
                                base_y,
                                t_min,
                                t_max,
                                pixel_bins,
                            );

                            plot_ui.line(
                                Line::new(PlotPoints::new(pts))
                                    .name(&track.label)
                                    .color(color)
                                    .width(1.8),
                            );
                        }

                        if let Some(ct) = self.cursor_time_sec {
                            plot_ui.vline(
                                VLine::new(ct)
                                    .color(cursor_color)
                                    .width(1.5)
                                    .name(format!("Cursor ({ct:.6} s)")),
                            );
                        }
                    })
                })
                .inner;

            if plot_resp.response.secondary_clicked() {
                self.cursor_time_sec = None;
            }

            let (scroll_y, zoom_delta, wheel_ctrl_y, hover_pos, primary_down, delta_x) =
                ui.input(|i| {
                    let mut wcy = 0.0_f32;
                    for ev in &i.events {
                        if let egui::Event::MouseWheel {
                            delta, modifiers, ..
                        } = ev
                        {
                            if modifiers.ctrl {
                                wcy += delta.y;
                            }
                        }
                    }
                    (
                        i.smooth_scroll_delta.y,
                        i.zoom_delta(),
                        wcy,
                        i.pointer.hover_pos(),
                        i.pointer.primary_down(),
                        i.pointer.delta().x,
                    )
                });

            let over_wave_area = hover_pos
                .map(|p| plot_rect.contains(p) || label_rect.contains(p))
                .unwrap_or(false);

            if over_wave_area {
                let zoom_factor = if (zoom_delta - 1.0).abs() > 0.001 {
                    Some((1.0 / zoom_delta as f64).clamp(0.5, 2.0))
                } else if wheel_ctrl_y.abs() > 0.0 {
                    Some(if wheel_ctrl_y > 0.0 { 0.82 } else { 1.0 / 0.82 })
                } else {
                    None
                };

                if let Some(factor) = zoom_factor {
                    let pivot_t = hover_pos
                        .map(|hp| {
                            plot_resp
                                .transform
                                .value_from_position(hp)
                                .x
                                .clamp(t_min, t_max)
                        })
                        .unwrap_or_else(|| 0.5 * (t_min + t_max));
                    zoom_window_fields(
                        &mut self.view_t_min,
                        &mut self.view_t_max,
                        &mut self.follow_tail,
                        factor,
                        pivot_t,
                        earliest_t,
                        latest_t,
                    );
                } else if scroll_y.abs() > 0.0 && max_offset > 0 {
                    let step = if scroll_y > 0.0 { -3isize } else { 3isize };
                    self.row_offset =
                        (self.row_offset as isize + step).clamp(0, max_offset as isize) as usize;
                }
            }

            if primary_down {
                if !self.drag_started_in_plot {
                    self.drag_started_in_plot =
                        hover_pos.map(|p| plot_rect.contains(p)).unwrap_or(false);
                }
                if self.drag_started_in_plot && delta_x.abs() > 0.0 {
                    self.drag_accum_px += delta_x.abs();
                    if self.drag_accum_px > 4.0 && !buf.is_empty() {
                        let view_span = (self.view_t_max - self.view_t_min).max(0.002);
                        let dt = -(delta_x as f64 / plot_rect.width().max(1.0) as f64) * view_span;
                        let new_min = (self.view_t_min + dt)
                            .clamp(earliest_t, (max_t - view_span).max(earliest_t));
                        self.view_t_min = new_min;
                        self.view_t_max = (new_min + view_span).min(max_t);
                        self.follow_tail = false;
                    }
                }
            } else {
                self.drag_accum_px = 0.0;
                self.drag_started_in_plot = false;
            }

            let painter = ui.painter_at(label_rect);
            painter.rect_filled(label_rect, 0.0, panel_bg);
            painter.line_segment(
                [label_rect.right_top(), label_rect.right_bottom()],
                egui::Stroke::new(
                    1.0,
                    if is_dark {
                        egui::Color32::from_rgb(70, 74, 84)
                    } else {
                        egui::Color32::from_rgb(180, 185, 195)
                    },
                ),
            );

            let row_sep_color = if is_dark {
                egui::Color32::from_rgb(45, 48, 56)
            } else {
                egui::Color32::from_rgb(205, 210, 218)
            };

            let xform = plot_resp.transform;
            for (vis_idx, track) in visible_slice.iter().enumerate() {
                let base_y = -(vis_idx as f64) * 1.45;
                let center_px = xform.position_from_point(&PlotPoint::new(t_min, base_y + 0.36));
                if center_px.y < label_rect.top() - 12.0 || center_px.y > label_rect.bottom() + 12.0
                {
                    continue;
                }

                let color = track_color(track.color_idx, is_dark);
                let text = if let Some(ct) = self.cursor_time_sec {
                    match sample_state_at_time(&buf, track.part_idx, track.cell_idx, ct) {
                        Some(v) => format!("{} [={}]", track.label, v),
                        None => track.label.clone(),
                    }
                } else {
                    track.label.clone()
                };

                painter.text(
                    egui::pos2(label_rect.left() + 8.0, center_px.y),
                    egui::Align2::LEFT_CENTER,
                    text,
                    egui::FontId::monospace(12.0),
                    color,
                );

                let base_px = xform.position_from_point(&PlotPoint::new(t_min, base_y));
                painter.line_segment(
                    [
                        egui::pos2(label_rect.left(), base_px.y),
                        egui::pos2(label_rect.right(), base_px.y),
                    ],
                    egui::Stroke::new(0.6, row_sep_color),
                );
            }

            let bar_resp = ui.allocate_rect(scrollbar_rect, egui::Sense::click_and_drag());
            let sb_painter = ui.painter_at(scrollbar_rect);
            sb_painter.rect_filled(
                scrollbar_rect,
                3.0,
                if is_dark {
                    egui::Color32::from_rgb(18, 20, 26)
                } else {
                    egui::Color32::from_rgb(228, 232, 238)
                },
            );
            sb_painter.rect_stroke(
                scrollbar_rect,
                3.0,
                egui::Stroke::new(
                    1.0,
                    if is_dark {
                        egui::Color32::from_rgb(75, 80, 92)
                    } else {
                        egui::Color32::from_rgb(160, 166, 178)
                    },
                ),
            );

            let bar_w = scrollbar_rect.width().max(40.0);
            let view_span = (self.view_t_max - self.view_t_min).clamp(0.002, total_span);
            let thumb_w = ((view_span / total_span) as f32 * bar_w).clamp(28.0, bar_w);
            let scrollable_span = (total_span - view_span).max(0.0);
            let norm_pos = if scrollable_span > 1e-9 {
                ((self.view_t_min - earliest_t) / scrollable_span).clamp(0.0, 1.0) as f32
            } else {
                0.0
            };
            let thumb_x = scrollbar_rect.left() + norm_pos * (bar_w - thumb_w);
            let thumb_rect = egui::Rect::from_min_size(
                egui::pos2(thumb_x, scrollbar_rect.top() + 2.0),
                egui::vec2(thumb_w, (scrollbar_rect.height() - 4.0).max(6.0)),
            );

            let thumb_color = if is_dark {
                if bar_resp.dragged() {
                    egui::Color32::from_rgb(145, 165, 195)
                } else if bar_resp.hovered() {
                    egui::Color32::from_rgb(115, 130, 155)
                } else {
                    egui::Color32::from_rgb(85, 95, 115)
                }
            } else if bar_resp.dragged() {
                egui::Color32::from_rgb(110, 128, 152)
            } else if bar_resp.hovered() {
                egui::Color32::from_rgb(135, 150, 170)
            } else {
                egui::Color32::from_rgb(165, 175, 190)
            };
            sb_painter.rect_filled(thumb_rect, 2.5, thumb_color);

            let sb_text_color = if is_dark {
                egui::Color32::from_rgb(230, 234, 240)
            } else {
                egui::Color32::from_rgb(25, 28, 35)
            };

            sb_painter.text(
                egui::pos2(scrollbar_rect.left() + 6.0, scrollbar_rect.center().y),
                egui::Align2::LEFT_CENTER,
                format!("{earliest_t:.2}s"),
                egui::FontId::monospace(11.0),
                sb_text_color,
            );
            sb_painter.text(
                egui::pos2(scrollbar_rect.center().x, scrollbar_rect.center().y),
                egui::Align2::CENTER_CENTER,
                format!("View: {:.3}s .. {:.3}s", self.view_t_min, self.view_t_max),
                egui::FontId::monospace(11.0),
                sb_text_color,
            );
            sb_painter.text(
                egui::pos2(scrollbar_rect.right() - 6.0, scrollbar_rect.center().y),
                egui::Align2::RIGHT_CENTER,
                format!("{max_t:.2}s"),
                egui::FontId::monospace(11.0),
                sb_text_color,
            );

            if !buf.is_empty() && scrollable_span > 1e-9 && (bar_w - thumb_w) > 1.0 {
                if bar_resp.dragged() {
                    let dx = bar_resp.drag_delta().x;
                    let dt = (dx / (bar_w - thumb_w)) as f64 * scrollable_span;
                    let new_min =
                        (self.view_t_min + dt).clamp(earliest_t, earliest_t + scrollable_span);
                    self.view_t_min = new_min;
                    self.view_t_max = new_min + view_span;
                    self.follow_tail = (self.view_t_max >= max_t - 0.01) && (self.polling);
                } else if bar_resp.clicked() {
                    if let Some(pos) = bar_resp.interact_pointer_pos() {
                        let frac = ((pos.x - scrollbar_rect.left()) / bar_w).clamp(0.0, 1.0) as f64;
                        let center_t = earliest_t + frac * total_span;
                        let new_min = (center_t - 0.5 * view_span)
                            .clamp(earliest_t, earliest_t + scrollable_span);
                        self.view_t_min = new_min;
                        self.view_t_max = new_min + view_span;
                        self.follow_tail = false;
                    }
                }
            }
        });

        self.show_bsdl_tool_popup(ctx);
    }
}

fn main() -> eframe::Result<()> {
    let options = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([1100.0, 700.0])
            .with_title("OpenWave V1.0"),
        ..Default::default()
    };
    eframe::run_native(
        "OpenWave",
        options,
        Box::new(|cc| Ok(Box::new(OpenWaveApp::new(cc)))),
    )
}
'@ | Set-Content -Encoding UTF8 "openwave\src\main.rs"

@'
# OpenWave - Project Handoff Summary (v23 / v0.23.0)

## 1. Project Identity & Licensing
- **Name:** OpenWave (`v0.23.0`, window title `"OpenWave V1.0"`)
- **Copyright / License:** `# OpenWave GUI v1.0` / `Copyright (c) 2026 Istvan Nagy. Licensed under MIT.` (embedded in `.ps1`, `Cargo.toml`, and all `.rs` files).
- **UI Header:** `"OpenWave"` / `"GUI by Istvan Nagy, underlying drivers by URJTAG project"`
- **Hardware Status Line:** Prefixed with `[HARDWARE CHAIN:]` in both idle and connected states.
- **Themes & Icon:** Follows Windows Dark/Light mode automatically (`set_visuals_of(Theme::Dark, ...)` + Light mode dark-blue dongle status, `panel_fill` pin-list background, and RGB-inverted signal/waveform colors). Starts maximized cleanly via `ViewportCommand::Maximized(true)`. `build.rs` embeds `ow_tr2.ico` via `winresource`.

## 2. Architecture
- **Frontend:** Rust (2021) + `eframe`/`egui`/`egui_plot` `0.29`, `rfd` `0.15`, `regex` `1.11`, `crossbeam-channel` `0.5`, `serde`/`serde_json` `1.0`, `portable-pty` `0.8`, `libloading` `0.8`, static CRT (`+crt-static`).
- **Native USB-Blaster (`src/blaster.rs`):** Dynamically loads 64-bit `ftd2xx.dll` (`ftd2xx64.dll` / `System32\ftd2xx.dll`) for clone-safe 16-byte chunked Byte-Shift + paced Bit-Bang TCK control. Auto-falls back to UrJTAG if no 64-bit DLL is found.
- **UrJTAG Backend (`src/urjtag.rs`):** Spawns `jtag.exe` inside an 8,192-column `portable-pty` ConPTY with CSI `H`/`C`/`b` handling, whitespace-insensitive `endian` sentinel sync, clean `try_wait` shutdown, 4s/3.5s `xpc_ext` timeouts, `1200 ms` `dr` deadline, and `resync_jtag_pty` on frame hiccups. Configures parts directly from Rust's `bsdl.rs`.

## 3. Locked-In Rules & Tools
- Strictly read-only `SAMPLE/PRELOAD` (`EXTEST` removed & blocked); unpowered/power-on auto-retry (`JTAG chain is broken` vs `live`); `Ctrl+Scroll` horizontal-only zoom + `Fit All` + bottom scrollbar; `_i`/`_o` split tracks sharing pin color; `Toggling Pins Only`; wildcard+OR filter; single yellow cursor.
- **`BSDLtool` popup:** Supports both **Altera (BSDL + `.pin`)** and **Xilinx (BSDL + `.csv` / `.pad`)** post-configuration BSDL generation.
- Verified on Altera MAX II `EPM240` (`0x020A10DD`) via `usbblaster` and Xilinx `xcf16p` (`0xE5058093`) + `Spartan-6` (`0x34028093`) via `xpc_ext` (`libusb-win32` 64-bit `libusb0.sys` in `System32\drivers\` + filter on `VID_03FD&PID_0008`).
'@ | Set-Content -Encoding UTF8 "openwave\HANDOFF.md"

Write-Host "`nAll files for OpenWave v23 created in .\openwave\!" -ForegroundColor Green
Write-Host "Next step: cd openwave; cargo build --release" -ForegroundColor Cyan
