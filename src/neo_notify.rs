//! Globo de notificación de Windows para la consola neoMemorial Soporte.
//! Aparece aunque la ventana esté cerrada o minimizada.

use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;

fn wide(s: &str) -> Vec<u16> {
    OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect()
}

fn fill(dst: &mut [u16], s: &str) {
    let w: Vec<u16> = s.encode_utf16().collect();
    let n = w.len().min(dst.len().saturating_sub(1));
    dst[..n].copy_from_slice(&w[..n]);
    dst[n] = 0;
}

/// Muestra un globo en el área de notificación. No bloquea: usa un hilo propio
/// con un ícono transitorio que se quita solo cuando el globo expira.
pub fn notify(title: &str, text: &str) {
    let title = title.to_owned();
    let text = text.to_owned();
    std::thread::spawn(move || unsafe {
        use winapi::um::shellapi::{
            Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIIF_INFO, NIM_ADD, NIM_DELETE,
            NOTIFYICONDATAW,
        };
        use winapi::um::winuser::{
            CreateWindowExW, DestroyWindow, LoadIconW, HWND_MESSAGE, IDI_INFORMATION,
        };

        let class = wide("STATIC");
        let hwnd = CreateWindowExW(
            0,
            class.as_ptr(),
            std::ptr::null(),
            0,
            0,
            0,
            0,
            0,
            HWND_MESSAGE,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            std::ptr::null_mut(),
        );
        if hwnd.is_null() {
            return;
        }

        let mut nid: NOTIFYICONDATAW = std::mem::zeroed();
        nid.cbSize = std::mem::size_of::<NOTIFYICONDATAW>() as u32;
        nid.hWnd = hwnd;
        nid.uID = 1;
        nid.uFlags = NIF_ICON | NIF_INFO;
        nid.hIcon = LoadIconW(std::ptr::null_mut(), IDI_INFORMATION);
        nid.dwInfoFlags = NIIF_INFO;
        fill(&mut nid.szInfoTitle, &title);
        fill(&mut nid.szInfo, &text);

        Shell_NotifyIconW(NIM_ADD, &mut nid);
        // El globo lo muestra Windows; mantenemos el ícono mientras dura.
        std::thread::sleep(std::time::Duration::from_secs(8));
        Shell_NotifyIconW(NIM_DELETE, &mut nid);
        DestroyWindow(hwnd);
    });
}
