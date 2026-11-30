const version = @import("build_options").version;
const authors = "Pieter te Brake & Mec Glandorff";
const name = "Pollock " ++ version;

pub const engine_uci = "id name " ++ name ++ "\nid author " ++ authors ++ "\n";
pub const engine_banner = name ++ " by " ++ authors ++ ".\n";
