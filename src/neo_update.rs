//! Autoactualización del cliente neoMemorial Soporte (QuickSupport).
//! Al abrir, consulta la versión publicada y, si hay una más nueva, baja el
//! nuevo .exe, reemplaza el archivo original y lo vuelve a lanzar.

use hbb_common::log;
use sha2::{Digest, Sha256};

fn base_url() -> String {
    option_env!("NEO_UPDATE_URL")
        .unwrap_or("https://neo.yt/soporte")
        .trim_end_matches('/')
        .to_owned()
}

fn local_build() -> u64 {
    option_env!("NEO_BUILD")
        .and_then(|s| s.trim().parse().ok())
        .unwrap_or(0)
}

fn http_text(url: &str, secs: u64) -> Option<String> {
    crate::hbbs_http::create_http_client_with_url(url)
        .get(url)
        .timeout(std::time::Duration::from_secs(secs))
        .send()
        .ok()?
        .error_for_status()
        .ok()?
        .text()
        .ok()
}

fn http_bytes(url: &str, secs: u64) -> Option<Vec<u8>> {
    crate::hbbs_http::create_http_client_with_url(url)
        .get(url)
        .timeout(std::time::Duration::from_secs(secs))
        .send()
        .ok()?
        .error_for_status()
        .ok()?
        .bytes()
        .ok()
        .map(|b| b.to_vec())
}

/// Devuelve true si lanzó la versión nueva (esta copia debe cerrarse).
pub fn check_and_update() -> bool {
    let local = local_build();
    if local == 0 {
        return false; // build desconocido (dev): no arriesgar
    }
    let Ok(outer) = std::env::var("NEO_OUTER_EXE") else {
        return false; // no sabemos qué archivo reemplazar
    };
    let outer = std::path::PathBuf::from(outer);
    if !outer.exists() {
        return false;
    }
    let base = base_url();
    // version.txt: 1ra línea el número de build; 2da línea opcional el sha256.
    let Some(txt) = http_text(&format!("{base}/version.txt"), 5) else {
        return false;
    };
    let mut lines = txt.lines();
    let Some(remote) = lines.next().and_then(|l| l.trim().parse::<u64>().ok()) else {
        return false;
    };
    if remote <= local {
        return false;
    }
    // El sha256 es obligatorio: sin él no se actualiza (evita bajar un exe
    // alterado si alguien manipulara el archivo publicado).
    let Some(expected_sha) = lines
        .next()
        .map(|s| s.trim().to_lowercase())
        .filter(|s| s.len() == 64 && s.bytes().all(|c| c.is_ascii_hexdigit()))
    else {
        log::error!("neo update: version.txt sin sha256 válido, no actualizo");
        return false;
    };
    log::info!("neo update: {local} -> {remote}, descargando");
    let Some(bytes) = http_bytes(&format!("{base}/soporte.exe"), 180) else {
        return false;
    };
    if bytes.len() < 1024 * 1024 {
        log::error!("neo update: descarga demasiado chica ({})", bytes.len());
        return false;
    }
    let mut h = Sha256::new();
    h.update(&bytes);
    let got: String = h.finalize().iter().map(|b| format!("{:02x}", b)).collect();
    if got != expected_sha {
        log::error!("neo update: sha256 no coincide, no actualizo");
        return false;
    }
    let tmp = std::env::temp_dir().join("neoMemorial-Soporte-update.exe");
    if std::fs::write(&tmp, &bytes).is_err() {
        return false;
    }
    // El empaquetador ya cerró, así que el .exe externo no está bloqueado.
    if let Err(e) = std::fs::copy(&tmp, &outer) {
        log::error!("neo update: no se pudo reemplazar el exe: {e}");
        let _ = std::fs::remove_file(&tmp);
        return false;
    }
    let _ = std::fs::remove_file(&tmp);
    match std::process::Command::new(&outer).spawn() {
        Ok(_) => true,
        Err(e) => {
            log::error!("neo update: no se pudo relanzar: {e}");
            false
        }
    }
}
