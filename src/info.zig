const version = @import("build_options").version;
const authors = "Pieter te Brake & Mec Glandorff";

pub fn engine(comptime uci: bool) []const u8 {
    const name = "Pollock " ++ version;

    return if (uci)
        name ++ "\nid author " ++ authors
    else
        name ++ "by " ++ authors ++ ".\n";
}
