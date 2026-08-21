const std = @import("std");
const vt = @import("ghostty-vt");
const boo = @import("boo-frames");
const epaper = @import("epaper.zig");
const idf = @import("idf.zig");

const tag = "ghostty-vt";

const source_cols = 100;
const source_rows = 41;
const cols = 50;
const rows = 21;

const cell_width = 4;
const cell_height = 4;
const canvas_width = cols * cell_width;
const canvas_height = rows * cell_height;
const canvas_x = @divTrunc(epaper.width - canvas_width, 2);
const canvas_y = @divTrunc(epaper.height - canvas_height, 2);

const full_refresh_every: u32 = 10;
const FrameError = error{
    InvalidFrameHeight,
    InvalidFrameWidth,
    InvalidFrameMarkup,
    UnsupportedFrameCharacter,
    SequenceTooLong,
};

const SourceCell = packed struct {
    level: u4 = 0,
    outline: bool = false,
};

const Cell = struct {
    character: u8 = ' ',
    outline: bool = false,
};

const Terminal = struct {
    parser: vt.Parser = .init(),
    cells: [rows][cols]Cell = @splat(@splat(.{})),
    cursor_x: usize = 0,
    cursor_y: usize = 0,
    outline: bool = false,

    fn deinit(self: *Terminal) void {
        self.parser.deinit();
    }

    fn feed(self: *Terminal, sequence: []const u8) void {
        for (sequence) |byte| {
            for (self.parser.next(byte)) |optional_action| {
                if (optional_action) |action| self.handle(action);
            }
        }
    }

    fn handle(self: *Terminal, action: vt.Parser.Action) void {
        switch (action) {
            .print => |codepoint| self.print(codepoint),
            .execute => |control| switch (control) {
                '\r' => self.cursor_x = 0,
                '\n' => self.lineFeed(),
                else => {},
            },
            .csi_dispatch => |command| self.csi(command),
            else => {},
        }
    }

    fn print(self: *Terminal, codepoint: u21) void {
        if (self.cursor_x >= cols) {
            self.cursor_x = 0;
            self.lineFeed();
        }
        self.cells[self.cursor_y][self.cursor_x] = .{
            .character = if (codepoint <= std.math.maxInt(u8))
                @intCast(codepoint)
            else
                '?',
            .outline = self.outline,
        };
        self.cursor_x += 1;
    }

    fn lineFeed(self: *Terminal) void {
        if (self.cursor_y + 1 < rows) self.cursor_y += 1;
    }

    fn csi(self: *Terminal, command: vt.Parser.Action.CSI) void {
        switch (command.final) {
            'H', 'f' => {
                self.cursor_y = csiCoordinate(command.params, 0, rows);
                self.cursor_x = csiCoordinate(command.params, 1, cols);
            },
            'J' => if (param(command.params, 0, 0) == 2) {
                self.cells = @splat(@splat(.{}));
            },
            'm' => self.sgr(command.params),
            else => {},
        }
    }

    fn sgr(self: *Terminal, params: []const u16) void {
        if (params.len == 0) {
            self.outline = false;
            return;
        }
        for (params) |value| switch (value) {
            0, 39 => self.outline = false,
            34 => self.outline = true,
            else => {},
        };
    }
};

// The parser contains a 2 KiB OSC buffer and the display grid is another
// 2 KiB. Keep this persistent state out of FreeRTOS's main-task stack.
var active_terminal: Terminal = .{};

pub noinline fn run(display: anytype) !void {
    const terminal = &active_terminal;

    idf.logInfo(tag, "running Ghostty +boo through libghostty-vt parser");

    var refresh_count: u32 = 0;
    while (true) {
        for (boo.frames) |frame| {
            try feedBooFrame(terminal, frame);
            drawTerminal(terminal, display);

            if (refresh_count % full_refresh_every == 0) {
                try display.refreshBase();
            } else {
                try display.refreshPartial();
            }
            refresh_count +%= 1;
        }
    }
}

fn feedBooFrame(terminal: *Terminal, frame: []const u8) FrameError!void {
    // These are real VT operations: hide the cursor, home it, reset SGR,
    // then rewrite the terminal grid with CRLF and blue outline spans.
    terminal.feed("\x1b[?25l\x1b[H\x1b[0m");

    const contents = std.mem.trimEnd(u8, frame, "\r\n");
    var line_iterator = std.mem.splitScalar(u8, contents, '\n');
    var top: [source_cols]SourceCell = undefined;
    var bottom: [source_cols]SourceCell = undefined;

    for (0..rows) |output_y| {
        try decodeSourceLine(line_iterator.next() orelse return error.InvalidFrameHeight, &top);
        if (output_y * 2 + 1 < source_rows) {
            try decodeSourceLine(line_iterator.next() orelse return error.InvalidFrameHeight, &bottom);
        } else {
            @memset(&bottom, .{});
        }

        var sequence: [384]u8 = undefined;
        var sequence_len: usize = 0;
        var outline: ?bool = null;

        for (0..cols) |output_x| {
            const source_x = output_x * 2;
            const sampled = maxCell(&.{
                top[source_x],
                top[source_x + 1],
                bottom[source_x],
                bottom[source_x + 1],
            });

            if (outline == null or outline.? != sampled.outline) {
                const sgr = if (sampled.outline) "\x1b[34m" else "\x1b[39m";
                try append(&sequence, &sequence_len, sgr);
                outline = sampled.outline;
            }
            if (sequence_len == sequence.len) return error.SequenceTooLong;
            sequence[sequence_len] = levelCharacter(sampled.level);
            sequence_len += 1;
        }

        try append(&sequence, &sequence_len, "\x1b[0m");
        if (output_y + 1 < rows) try append(&sequence, &sequence_len, "\r\n");
        terminal.feed(sequence[0..sequence_len]);
    }

    if (line_iterator.next() != null) return error.InvalidFrameHeight;
}

fn param(params: []const u16, index: usize, default: u16) u16 {
    if (index >= params.len or params[index] == 0) return default;
    return params[index];
}

fn csiCoordinate(params: []const u16, index: usize, limit: usize) usize {
    const one_based = param(params, index, 1);
    return @min(@as(usize, one_based - 1), limit - 1);
}

fn decodeSourceLine(line: []const u8, cells: *[source_cols]SourceCell) FrameError!void {
    @memset(cells, .{});

    const open_tag = "<span class=\"b\">";
    const close_tag = "</span>";
    var byte_index: usize = 0;
    var cell_index: usize = 0;
    var outline = false;
    while (byte_index < line.len) {
        if (line[byte_index] == '<') {
            if (std.mem.startsWith(u8, line[byte_index..], open_tag)) {
                if (outline) return error.InvalidFrameMarkup;
                outline = true;
                byte_index += open_tag.len;
            } else if (std.mem.startsWith(u8, line[byte_index..], close_tag)) {
                if (!outline) return error.InvalidFrameMarkup;
                outline = false;
                byte_index += close_tag.len;
            } else {
                return error.InvalidFrameMarkup;
            }
            continue;
        }

        if (cell_index == cells.len) return error.InvalidFrameWidth;

        const level: u4 = if (line[byte_index] == 0xC2 and
            byte_index + 1 < line.len and line[byte_index + 1] == 0xB7)
        middle_dot: {
            byte_index += 2;
            break :middle_dot 1;
        } else ascii: {
            const value = frameDensity(line[byte_index]) orelse return error.UnsupportedFrameCharacter;
            byte_index += 1;
            break :ascii value;
        };

        cells[cell_index] = .{ .level = level, .outline = outline };
        cell_index += 1;
    }

    if (outline) return error.InvalidFrameMarkup;
    if (cell_index != cells.len) return error.InvalidFrameWidth;
}

fn maxCell(cells: []const SourceCell) SourceCell {
    var result: SourceCell = .{};
    for (cells) |cell| {
        if (cell.level > result.level) {
            result = cell;
        } else if (cell.level == result.level) {
            result.outline = result.outline or cell.outline;
        }
    }
    return result;
}

fn append(buffer: []u8, len: *usize, value: []const u8) FrameError!void {
    if (len.* > buffer.len) return error.SequenceTooLong;
    if (value.len > buffer.len - len.*) return error.SequenceTooLong;
    @memcpy(buffer[len.*..][0..value.len], value);
    len.* += value.len;
}

fn frameDensity(character: u8) ?u4 {
    return switch (character) {
        ' ' => 0,
        '.', '~' => 1,
        'o' => 2,
        'x' => 3,
        '+' => 4,
        '=' => 5,
        '*' => 6,
        '%' => 7,
        '$' => 8,
        '@' => 10,
        else => null,
    };
}

fn density(character: u8) u4 {
    return switch (character) {
        ' ' => 0,
        '.', '~' => 1,
        'o' => 2,
        'x' => 3,
        '+' => 4,
        '=' => 5,
        '*' => 6,
        '%' => 7,
        '$' => 8,
        '@' => 10,
        else => 0,
    };
}

fn levelCharacter(level: u4) u8 {
    return " .ox+=*%$@@"[level];
}

fn drawTerminal(terminal: *const Terminal, display: anytype) void {
    display.clear();

    for (0..rows) |y| {
        for (terminal.cells[y], 0..) |cell, x| {
            var level = density(cell.character);
            if (cell.outline) level = @min(level + 2, 10);
            drawDensityCell(display, @intCast(x), @intCast(y), level);
        }
    }
}

const bayer = [16]u4{
    0,  8,  2,  10,
    12, 4,  14, 6,
    3,  11, 1,  9,
    15, 7,  13, 5,
};

fn drawDensityCell(display: anytype, cell_x: i32, cell_y: i32, level: u4) void {
    const threshold: u8 = @divTrunc(@as(u8, level) * 16 + 9, 10);
    for (0..cell_height) |pixel_y| {
        for (0..cell_width) |pixel_x| {
            const index = pixel_y * cell_width + pixel_x;
            if (bayer[index] >= threshold) continue;
            display.pixel(
                canvas_x + cell_x * cell_width + @as(i32, @intCast(pixel_x)),
                canvas_y + cell_y * cell_height + @as(i32, @intCast(pixel_y)),
                true,
            );
        }
    }
}

test "Ghostty parser applies cursor movement and SGR to the grid" {
    var terminal: Terminal = .{};
    defer terminal.deinit();

    terminal.feed("\x1b[2;3H\x1b[34m@\x1b[39m.\r\nx");

    try std.testing.expectEqual(Cell{ .character = '@', .outline = true }, terminal.cells[1][2]);
    try std.testing.expectEqual(Cell{ .character = '.', .outline = false }, terminal.cells[1][3]);
    try std.testing.expectEqual(Cell{ .character = 'x', .outline = false }, terminal.cells[2][0]);
}

test "Ghostty parser homes the cursor between animation frames" {
    var terminal: Terminal = .{};
    defer terminal.deinit();

    terminal.feed("old\x1b[Hnew");

    try std.testing.expectEqualStrings("new", &.{
        terminal.cells[0][0].character,
        terminal.cells[0][1].character,
        terminal.cells[0][2].character,
    });
}

test "sampled Ghostty boo frame is rendered through VT actions" {
    var terminal: Terminal = .{};
    defer terminal.deinit();

    try feedBooFrame(&terminal, boo.frames[0]);

    var ink_cells: usize = 0;
    var outline_cells: usize = 0;
    for (terminal.cells) |line| {
        for (line) |cell| {
            if (cell.character != ' ') ink_cells += 1;
            if (cell.outline) outline_cells += 1;
        }
    }
    try std.testing.expect(ink_cells > 100);
    try std.testing.expect(outline_cells > 10);
}
