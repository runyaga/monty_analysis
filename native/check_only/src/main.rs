#[cfg(not(feature = "checker15"))]
mod signature_db;
#[cfg(not(feature = "checker15"))]
mod signatures;
use monty_type_checking::{SourceFile, TypeCheckContext, TypeChecker};
use monty_types::{ModuleStub, TypeCheckingConfig, TypeCheckingFormat};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    io::{self, Read},
    process::ExitCode,
};

#[cfg(not(any(feature = "checker15", feature = "checker16")))]
const REVISION: &str = "46a2daa8a6273216bd3969d23576bfcfa998b460";
#[cfg(not(any(feature = "checker15", feature = "checker16")))]
const VERSION: &str = "1.7.0";
#[cfg(feature = "checker15")]
const REVISION: &str = "c707204276f017ce683061e9b8f5ee2b05243359";
#[cfg(feature = "checker15")]
const VERSION: &str = "1.5.0";

#[cfg(feature = "checker16")]
const REVISION: &str = "3f89dcbf82071896efb5e3ded507db4191e8d829";
#[cfg(feature = "checker16")]
const VERSION: &str = "1.6.0";
#[cfg(not(feature = "checker15"))]
fn source_hash() -> String {
    use sha2::{Digest, Sha256};
    let mut hash = Sha256::new();
    for source in [
        include_bytes!("main.rs").as_slice(),
        include_bytes!("signature_db.rs").as_slice(),
        include_bytes!("signatures.rs").as_slice(),
    ] {
        hash.update(source);
    }
    #[cfg(feature = "checker16")]
    let crate_inputs = (
        include_bytes!("../comparison16/Cargo.toml").as_slice(),
        include_bytes!("../comparison16/Cargo.lock").as_slice(),
    );
    #[cfg(not(feature = "checker16"))]
    let crate_inputs = (
        include_bytes!("../Cargo.toml").as_slice(),
        include_bytes!("../Cargo.lock").as_slice(),
    );
    hash.update(crate_inputs.0);
    hash.update(crate_inputs.1);
    format!("{:x}", hash.finalize())
}

#[cfg(feature = "checker15")]
fn source_hash() -> &'static str {
    "410f1b49c9fef729e02ec4f9f85cee96e927eae5bd386bb736c3dde07971723f"
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Stub {
    source: String,
    path: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Request {
    schema: u32,
    source: String,
    path: String,
    #[serde(default)]
    global_stub: Option<Stub>,
    #[serde(default)]
    modules: BTreeMap<String, String>,
    #[serde(default)]
    prelude: String,
}

fn virtual_path(path: &str) -> Result<(), String> {
    if path.is_empty()
        || path.starts_with('/')
        || path.contains('\\')
        || path.contains(':')
        || path.split('/').any(|p| p == ".." || p.is_empty())
    {
        return Err("expected a relative virtual source path".into());
    }
    Ok(())
}

fn check(input: &str) -> Result<Option<String>, String> {
    let request: Request = serde_json::from_str(input).map_err(|e| e.to_string())?;
    if request.schema != 1 {
        return Err("unsupported schema".into());
    }
    virtual_path(&request.path)?;
    if let Some(stub) = &request.global_stub {
        virtual_path(&stub.path)?;
    }
    let source = SourceFile::new(&request.source, &request.path);
    let stub = request
        .global_stub
        .as_ref()
        .map(|s| SourceFile::new(&s.source, &s.path));
    let modules = request
        .modules
        .iter()
        .map(|(name, source)| ModuleStub::new(name, source).map_err(|e| e.to_string()))
        .collect::<Result<Vec<_>, _>>()?;
    let config = TypeCheckingConfig {
        format: TypeCheckingFormat::Json,
        color: false,
    };
    let mut checker = TypeChecker::default();
    let result = if modules.is_empty() && request.prelude.is_empty() {
        checker.run(&source, stub.as_ref(), config)
    } else {
        let context = TypeCheckContext {
            stubs: stub.as_ref(),
            module_stubs: &modules,
            prelude: &request.prelude,
        };
        checker.run_with(&source, &context, config)
    };
    result.map(|d| d.map(|d| d.to_string()))
}

fn response(status: &str, diagnostics: Option<String>, error: Option<String>) -> Value {
    json!({"schema": 1, "checker_version": VERSION, "checker_revision": REVISION,
        "checker_source_hash": source_hash(),
        "backend": "monty-type-checking", "status": status,
        "diagnostics": diagnostics, "error": error})
}

fn main() -> ExitCode {
    #[cfg(not(feature = "checker15"))]
    {
        let args: Vec<String> = std::env::args().skip(1).collect();
        if args.first().is_some_and(|a| a == "signatures") {
            let result = std::panic::catch_unwind(|| {
                if args.len() != 2 {
                    return Err("usage: monty-check-only signatures FILE.pyi".into());
                }
                signatures::extract(&args[1])
            })
            .unwrap_or_else(|_| Err("upstream signature extraction panic".into()));
            return match result {
                Ok(value) => {
                    let partial = value["status"] == "partial";
                    println!("{value}");
                    ExitCode::from(if partial { 1 } else { 0 })
                }
                Err(error) => {
                    println!("{}", response("internal-error", None, Some(error)));
                    ExitCode::from(2)
                }
            };
        }
    }
    let outcome = std::panic::catch_unwind(|| {
        if std::env::args_os().len() != 1 {
            return Err("command-line operations are unsupported".into());
        }
        let mut input = String::new();
        io::stdin()
            .read_to_string(&mut input)
            .map_err(|e| e.to_string())?;
        check(&input)
    })
    .unwrap_or_else(|_| Err("upstream checker panic".into()));
    let (code, value) = match outcome {
        Ok(None) => (0, response("clean", None, None)),
        Ok(Some(diagnostics)) => (1, response("diagnostics", Some(diagnostics), None)),
        Err(error) => (2, response("internal-error", None, Some(error))),
    };
    println!("{value}");
    ExitCode::from(code)
}
