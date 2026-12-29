#![forbid(unsafe_code)]

use loom_tools::{
    Value, check::Environment, json, protocol::Fields, runner::shot::capture, scenario::Scenario,
};
use std::{
    env, fs,
    path::PathBuf,
    process::{self, Command},
    time::{SystemTime, UNIX_EPOCH},
};

struct Fixture(PathBuf);

impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

#[test]
fn shot_uses_the_portable_renderer_only_when_the_companion_is_absent() {
    let path = env::temp_dir().join(format!(
        "loom-cli-shot-{}-{}",
        process::id(),
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    fs::create_dir(&path).unwrap();
    let fixture = Fixture(path);
    let executable = fixture.0.join(format!("loomc{}", env::consts::EXE_SUFFIX));
    fs::copy(env!("CARGO_BIN_EXE_loomc"), &executable).unwrap();
    let page = fixture.0.join("page.loom");
    fs::write(
        &page,
        r##"Rect().fill("#dc4242").fillWidth().fillHeight()"##,
    )
    .unwrap();
    fs::write(
        fixture.0.join("page.mock.json"),
        r#"{"width":24,"height":20}"#,
    )
    .unwrap();
    let shot = || {
        Command::new(&executable)
            .current_dir(&fixture.0)
            .args(["shot", "page.loom", "out.png", "--json"])
            .output()
            .unwrap()
    };
    let output = shot();
    assert!(output.status.success(), "{output:?}");
    let report = json::parse(std::str::from_utf8(&output.stdout).unwrap()).unwrap();
    assert_eq!(report.field("ok"), &Value::Bool(true));
    assert_eq!(
        (report.integer("width"), report.integer("height")),
        (Some(48), Some(40))
    );
    let png = fixture.0.join("out.png");
    let scenario = Scenario {
        width: Some(24.),
        height: Some(20.),
        ..Scenario::default()
    };
    let expected = capture(&page, &Environment::default(), &scenario).unwrap();
    assert_eq!(fs::read(&png).unwrap(), expected.png);
    fs::remove_file(&png).unwrap();

    fs::write(&page, r#"Text("hello")"#).unwrap();
    let unsupported = shot();
    assert_eq!(unsupported.status.code(), Some(1), "{unsupported:?}");
    let error = json::parse(std::str::from_utf8(&unsupported.stdout).unwrap()).unwrap();
    assert_eq!(error.field("ok"), &Value::Bool(false));
    assert_eq!(error.string("error"), Some("screenshot cannot draw text"));
    assert!(!png.exists());

    let companion = fixture
        .0
        .join(format!("loomc-runtime{}", env::consts::EXE_SUFFIX));
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::write(&companion, "#!/bin/sh\nprintf '%s\\n' \"$@\"\nexit 27\n").unwrap();
        fs::set_permissions(&companion, fs::Permissions::from_mode(0o755)).unwrap();
        let installed = shot();
        assert_eq!(installed.status.code(), Some(27), "{installed:?}");
        assert_eq!(installed.stdout, b"shot\npage.loom\nout.png\n--json\n");
        assert!(!png.exists());
        fs::remove_file(&companion).unwrap();
    }
    fs::create_dir(companion).unwrap();
    let broken = shot();
    assert_eq!(broken.status.code(), Some(1), "{broken:?}");
    assert!(broken.stderr.starts_with(b"loomc-runtime: "), "{broken:?}");
    assert!(!png.exists());
}
