use lnu_elytra::{csvpn_converter, flutter::FError};

/// The SDK resolves all current routes relative to the same teaching backend.
/// Convert that directory once so FClient and WebView2 use the same origin.
pub fn csvpn_backend() -> Result<String, FError> {
    let base = "http://jw.lingnan.edu.cn/"
        .parse()
        .map_err(lnu_elytra::Error::UrlParseError)?;
    let login = csvpn_converter(base)?
        .join("./")
        .map_err(lnu_elytra::Error::UrlParseError)?
        .to_string();
    Ok(login)
}

#[cfg(test)]
mod tests {
    use super::*;
    use lnu_elytra::def;

    #[test]
    fn routes_match_the_sdk_converter() {
        for route in [
            def::JZIOTLOGIN_URL,
            def::LOGIN_URL,
            def::SELECT_COURSE_HTML_URL,
            def::SELECT_COURSE_DISPLAY_URL,
            def::SELECT_COURSE_PART_DISPLAY_URL,
            def::SELECT_COURSE_QUERY_DO_WITH_COURSE_ID_URL,
            def::SELECT_COURSE_URL,
            def::SELECT_COURSE_URL_JK,
        ] {
            let direct = format!("http://jw.lingnan.edu.cn/{route}");
            let proxied = csvpn_converter(direct.parse().unwrap()).unwrap();
            assert_eq!(
                proxied.origin().ascii_serialization(),
                "https://csvpn.lingnan.edu.cn"
            );
            assert_eq!(
                format!(
                    "{}{route}",
                    csvpn_backend().unwrap_or_else(|e| panic!("{}", e.error))
                ),
                proxied.as_str()
            );
        }
    }
}
