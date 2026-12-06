# Conversion policy

Host annotations enforce eager recursive input conversion and outbound validation. CPython annotations alone do not enforce these constraints. Conversion faults raise TypeError before handler entry (upstream crates/monty-python/src/external.rs:105 at 1.7.0).
