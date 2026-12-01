const std = @import("std");
const Io = std.Io;

const pollock = @import("pollock");
const info = pollock.info;
const Output = pollock.Output;
const Uci = pollock.Uci;

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);

    var stdin_buffer: [65536]u8 = undefined;
    var stdin_file_reader: Io.File.Reader = .init(.stdin(), init.io, &stdin_buffer);

    // The one Output instance. It must outlive, and not move under, everything that points to it.
    var output: Output = .init(&stdout_file_writer.interface, init.io);

    output.print(banner ++ "\n\n" ++ info.engine_banner, .{});

    var uci: Uci = undefined;
    try uci.init(init.gpa, init.io, args, &stdin_file_reader.interface, &output);
    defer uci.deinit();

    try uci.loop();
}

const banner =
    \\8 888888888o       ,o888888o.     8 8888         8 8888         ,o888888o.         ,o888888o.    8 8888     ,88' 
    \\8 8888    `88.  . 8888     `88.   8 8888         8 8888      . 8888     `88.      8888     `88.  8 8888    ,88'  
    \\8 8888     `88 ,8 8888       `8b  8 8888         8 8888     ,8 8888       `8b  ,8 8888       `8. 8 8888   ,88'   
    \\8 8888     ,88 88 8888        `8b 8 8888         8 8888     88 8888        `8b 88 8888           8 8888  ,88'    
    \\8 8888.   ,88' 88 8888         88 8 8888         8 8888     88 8888         88 88 8888           8 8888 ,88'     
    \\8 888888888P'  88 8888         88 8 8888         8 8888     88 8888         88 88 8888           8 8888 88'      
    \\8 8888         88 8888        ,8P 8 8888         8 8888     88 8888        ,8P 88 8888           8 888888<       
    \\8 8888         `8 8888       ,8P  8 8888         8 8888     `8 8888       ,8P  `8 8888       .8' 8 8888 `Y8.     
    \\8 8888          ` 8888     ,88'   8 8888         8 8888      ` 8888     ,88'      8888     ,88'  8 8888   `Y8.   
    \\8 8888             `8888888P'     8 888888888888 8 888888888888 `8888888P'         `8888888P'    8 8888     `Y8. 
;
