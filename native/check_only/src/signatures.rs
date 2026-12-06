use crate::signature_db::MemoryDb;
use ruff_db::{files::system_path_to_file, parsed::parsed_module, system::DbWithWritableSystem};
use ruff_python_ast::{self as ast, Stmt};
use ruff_text_size::Ranged;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use ty_python_semantic::{Db, HasType, SemanticModel};

fn text(source: &str, node: &impl Ranged) -> String {
    source[usize::from(node.range().start())..usize::from(node.range().end())].to_owned()
}

fn resolved(node: &impl HasType, model: &SemanticModel<'_>) -> Value {
    node.inferred_type(model)
        .map(|ty| {
            json!({
                "display": ty.display(model.db(), &model.program_environment()).to_string(),
                "representation": "ty-display-not-stable-type-schema"
            })
        })
        .unwrap_or(Value::Null)
}

fn parameter(
    source: &str,
    p: &ast::Parameter,
    default: Option<&ast::Expr>,
    kind: &str,
    model: &SemanticModel<'_>,
) -> Value {
    json!({"name": p.name.as_str(), "kind": kind,
        "annotation": p.annotation.as_ref().map(|a| text(source, a.as_ref())),
        "resolved_binding_type": resolved(p, model),
        "resolved_annotation": p.annotation.as_ref().map(|a| resolved(a.as_ref(), model)),
        "default": default.map(|d| json!({"source": text(source, d),
            "status": "unevaluated", "inferred_type": resolved(d, model)}))})
}

fn unsupported_part(node: &impl Ranged, reason: &str, unsupported: &mut Vec<Value>) {
    unsupported.push(
        json!({"span": [u32::from(node.range().start()), u32::from(node.range().end())],
        "reason": reason}),
    );
}

fn declarations(
    source: &str,
    body: &[Stmt],
    prefix: &str,
    model: &SemanticModel<'_>,
    functions: &mut Vec<Value>,
    unsupported: &mut Vec<Value>,
) {
    for stmt in body {
        match stmt {
            Stmt::FunctionDef(f) => {
                if let Some(params) = &f.type_params {
                    unsupported_part(
                        params.as_ref(),
                        "function type parameters are not exported",
                        unsupported,
                    );
                }
                let mut params = Vec::new();
                let p = &f.parameters;
                for arg in &p.posonlyargs {
                    params.push(parameter(
                        source,
                        &arg.parameter,
                        arg.default(),
                        "positional_only",
                        model,
                    ));
                }
                for arg in &p.args {
                    params.push(parameter(
                        source,
                        &arg.parameter,
                        arg.default(),
                        "positional_or_keyword",
                        model,
                    ));
                }
                if let Some(arg) = &p.vararg {
                    params.push(parameter(source, arg, None, "var_positional", model));
                }
                for arg in &p.kwonlyargs {
                    params.push(parameter(
                        source,
                        &arg.parameter,
                        arg.default(),
                        "keyword_only",
                        model,
                    ));
                }
                if let Some(arg) = &p.kwarg {
                    params.push(parameter(source, arg, None, "var_keyword", model));
                }
                functions.push(json!({"qualified_name": format!("{prefix}{}", f.name),
                    "span": [u32::from(f.range.start()), u32::from(f.range.end())],
                    "async": f.is_async, "decorators": f.decorator_list.iter().map(|d| text(source, &d.expression)).collect::<Vec<_>>(),
                    "parameters": params, "return": {"annotation": f.returns.as_ref().map(|a| text(source, a.as_ref())),
                        "resolved_type": f.returns.as_ref().map(|a| resolved(a.as_ref(), model))},
                    "resolved_callable": resolved(f, model)}));
            }
            Stmt::ClassDef(c) => {
                if let Some(params) = &c.type_params {
                    unsupported_part(
                        params.as_ref(),
                        "class type parameters are not exported",
                        unsupported,
                    );
                }
                if let Some(arguments) = &c.arguments {
                    unsupported_part(
                        arguments.as_ref(),
                        "class bases and keywords are not exported",
                        unsupported,
                    );
                }
                for decorator in &c.decorator_list {
                    unsupported_part(decorator, "class decorators are not exported", unsupported);
                }
                declarations(
                    source,
                    &c.body,
                    &format!("{prefix}{}.", c.name),
                    model,
                    functions,
                    unsupported,
                );
            }
            Stmt::AnnAssign(field) => {
                unsupported_part(field, "annotated fields are not exported", unsupported);
            }
            Stmt::Assign(assignment) if !prefix.is_empty() => {
                unsupported_part(
                    assignment,
                    "class assignments are not exported",
                    unsupported,
                );
            }
            Stmt::TypeAlias(alias) if !prefix.is_empty() => {
                unsupported_part(alias, "class aliases are not exported", unsupported);
            }
            Stmt::Import(_)
            | Stmt::ImportFrom(_)
            | Stmt::TypeAlias(_)
            | Stmt::Assign(_)
            | Stmt::Expr(_)
            | Stmt::Pass(_) => {}
            _ => unsupported.push(
                json!({"span": [u32::from(stmt.range().start()), u32::from(stmt.range().end())],
                "reason": "declarations under this statement are not exported"}),
            ),
        }
    }
}

pub fn extract(path: &str) -> Result<Value, String> {
    if !path.ends_with(".pyi") {
        return Err("signatures requires a .pyi file".into());
    }
    let source = std::fs::read_to_string(path).map_err(|e| e.to_string())?;
    ruff_python_parser::parse_module(&source).map_err(|e| e.to_string())?;
    let mut db = MemoryDb::default();
    let virtual_path = "/signature_input.pyi";
    db.write_file(virtual_path, &source)
        .map_err(|e| e.to_string())?;
    let file = system_path_to_file(&db, virtual_path).map_err(|e| e.to_string())?;
    let program_file = db.program_file(file);
    let diagnostics = ty_python_semantic::check_file_unwrap(&db, program_file);
    let diagnostics = diagnostics.iter().map(|d| json!({
        "id": d.id().to_string(), "severity": format!("{:?}", d.severity()),
        "message": d.headline_message(),
        "span": d.primary_span().and_then(|s| s.range()).map(|r| [u32::from(r.start()), u32::from(r.end())])
    })).collect::<Vec<_>>();
    let module = parsed_module(&db, program_file.python_file(&db)).load(&db);
    let model = SemanticModel::new(&db, program_file);
    let mut functions = Vec::new();
    let mut unsupported = Vec::new();
    declarations(
        &source,
        &module.syntax().body,
        "",
        &model,
        &mut functions,
        &mut unsupported,
    );
    Ok(
        json!({"schema": 1, "status": if diagnostics.is_empty() && unsupported.is_empty() { "extracted" } else { "partial" }, "capability_profile": "experimental-syntax-and-ty-display",
        "checker_version": crate::VERSION, "checker_revision": crate::REVISION,
        "checker_source_hash": crate::source_hash(),
        "source_sha256": format!("{:x}", Sha256::digest(source.as_bytes())),
        "path": path, "functions": functions, "unsupported": unsupported,
        "diagnostics": diagnostics,
        "limitations": ["Resolved types are display strings, not a structural type algebra.",
            "Defaults are source expressions, never evaluated.",
            "Overloads are separate source declarations, not a resolved overload set.",
            "Exports, re-exports, inherited members and bridge compatibility are not computed."]}),
    )
}
