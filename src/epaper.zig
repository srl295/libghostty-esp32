const font = @import("font8x8.zig");

pub const width: i32 = 250;
pub const height: i32 = 122;

const pin_sck: c_int = 18;
const pin_mosi: c_int = 23;
const pin_cs: c_int = 5;
const pin_dc: c_int = 17;
const pin_rst: c_int = 16;
const pin_busy: c_int = 4;

const native_w: i32 = 122;
const native_h: i32 = 250;
const stride: usize = 16;
const framebuffer_size: usize = stride * @as(usize, native_h);
const busy_timeout_us: i64 = 5_000_000;

pub fn Display(comptime Hal: type) type {
    return struct {
        const Self = @This();

        pub const Error = Hal.Error || error{PanelBusyTimeout};

        hal: *Hal,
        framebuffer: [framebuffer_size]u8 align(4) = @splat(0xFF),

        pub fn create(hal: *Hal) Self {
            return .{ .hal = hal };
        }

        fn send(self: *Self, is_data: bool, value: u8) Error!void {
            try self.hal.gpioSet(pin_dc, is_data);
            try self.hal.gpioSet(pin_cs, false);

            const byte = [_]u8{value};
            self.hal.spiTx(&byte) catch |err| {
                self.hal.gpioSet(pin_cs, true) catch |release_err| return release_err;
                return err;
            };
            try self.hal.gpioSet(pin_cs, true);
        }

        fn command(self: *Self, value: u8) Error!void {
            try self.send(false, value);
        }

        fn data(self: *Self, value: u8) Error!void {
            try self.send(true, value);
        }

        fn waitIdle(self: *Self) Error!void {
            const started_at = self.hal.nowUs();
            while (self.hal.gpioGet(pin_busy)) {
                if (self.hal.nowUs() - started_at >= busy_timeout_us) {
                    return error.PanelBusyTimeout;
                }
                self.hal.yieldTick();
            }
            self.hal.delayUs(10_000);
        }

        fn resetPanel(self: *Self) Error!void {
            try self.hal.gpioSet(pin_rst, true);
            self.hal.delayUs(20_000);
            try self.hal.gpioSet(pin_rst, false);
            self.hal.delayUs(2_000);
            try self.hal.gpioSet(pin_rst, true);
            self.hal.delayUs(20_000);
        }

        fn setWindow(self: *Self) Error!void {
            try self.command(0x44);
            try self.data(0);
            try self.data(@intCast(@divTrunc(native_w - 1, 8)));
            try self.command(0x45);
            try self.data(0);
            try self.data(0);
            try self.data(@intCast(native_h - 1));
            try self.data(@intCast(@divTrunc(native_h - 1, 256)));
        }

        fn setCursor(self: *Self) Error!void {
            try self.command(0x4E);
            try self.data(0);
            try self.command(0x4F);
            try self.data(0);
            try self.data(0);
        }

        fn turnOn(self: *Self) Error!void {
            try self.command(0x22);
            try self.data(0xF7);
            try self.command(0x20);
            try self.waitIdle();
        }

        fn turnOnPartial(self: *Self) Error!void {
            try self.command(0x22);
            try self.data(0xFF);
            try self.command(0x20);
            try self.waitIdle();
        }

        fn writeRam(self: *Self, ram_command: u8) Error!void {
            try self.setWindow();
            try self.setCursor();
            try self.command(ram_command);
            try self.hal.gpioSet(pin_dc, true);
            try self.hal.gpioSet(pin_cs, false);

            self.hal.spiTx(&self.framebuffer) catch |err| {
                self.hal.gpioSet(pin_cs, true) catch |release_err| return release_err;
                return err;
            };
            try self.hal.gpioSet(pin_cs, true);
        }

        pub fn initialize(self: *Self) Error!void {
            const outputs: u64 =
                (@as(u64, 1) << @as(u6, @intCast(pin_cs))) |
                (@as(u64, 1) << @as(u6, @intCast(pin_dc))) |
                (@as(u64, 1) << @as(u6, @intCast(pin_rst)));
            try self.hal.gpioOutput(outputs);
            try self.hal.gpioInputPullup(@as(u64, 1) << @as(u6, @intCast(pin_busy)));

            try self.hal.gpioSet(pin_cs, true);
            try self.hal.gpioSet(pin_dc, true);
            try self.hal.gpioSet(pin_rst, true);

            try self.hal.spiInit(pin_sck, pin_mosi, framebuffer_size);

            self.fill(false);
            try self.resetPanel();

            try self.waitIdle();
            try self.command(0x12);
            try self.waitIdle();

            try self.command(0x01);
            try self.data(0xF9);
            try self.data(0x00);
            try self.data(0x00);

            try self.command(0x11);
            try self.data(0x03);

            try self.setWindow();
            try self.setCursor();

            try self.command(0x3C);
            try self.data(0x05);

            try self.command(0x21);
            try self.data(0x00);
            try self.data(0x80);

            try self.command(0x18);
            try self.data(0x80);
            try self.waitIdle();
        }

        pub fn fill(self: *Self, black: bool) void {
            const value: u8 = if (black) 0x00 else 0xFF;
            @memset(&self.framebuffer, value);
        }

        pub fn clear(self: *Self) void {
            self.fill(false);
        }

        pub fn pixel(self: *Self, x: i32, y: i32, black: bool) void {
            if (x < 0 or x >= width or y < 0 or y >= height) return;

            const native_x = y;
            const native_y = native_h - 1 - x;
            const index: usize = @as(usize, @intCast(native_y)) * stride +
                @as(usize, @intCast(@divTrunc(native_x, 8)));
            const bit: u3 = @intCast(@mod(native_x, 8));
            const mask: u8 = @as(u8, 0x80) >> bit;
            if (black) {
                self.framebuffer[index] &= ~mask;
            } else {
                self.framebuffer[index] |= mask;
            }
        }

        pub fn text(self: *Self, x: i32, y: i32, message: []const u8, scale_in: i32) void {
            const scale = @max(scale_in, 1);
            var cursor = x;
            for (message) |input| {
                const character = if (input < 0x20 or input > 0x7F) '?' else input;
                const glyph = font.glyphs[character - 0x20];
                for (0..8) |row| {
                    const bits = glyph[row];
                    for (0..8) |column| {
                        const bit: u3 = @intCast(column);
                        if ((bits & (@as(u8, 1) << bit)) == 0) continue;
                        var scale_y: i32 = 0;
                        while (scale_y < scale) : (scale_y += 1) {
                            var scale_x: i32 = 0;
                            while (scale_x < scale) : (scale_x += 1) {
                                self.pixel(
                                    cursor + @as(i32, @intCast(column)) * scale + scale_x,
                                    y + @as(i32, @intCast(row)) * scale + scale_y,
                                    true,
                                );
                            }
                        }
                    }
                }
                cursor += 8 * scale;
            }
        }

        pub fn rect(self: *Self, x: i32, y: i32, rect_width: i32, rect_height: i32, black: bool) void {
            var draw_y = y;
            while (draw_y < y + rect_height) : (draw_y += 1) {
                var draw_x = x;
                while (draw_x < x + rect_width) : (draw_x += 1) {
                    self.pixel(draw_x, draw_y, black);
                }
            }
        }

        pub fn refresh(self: *Self) Error!void {
            try self.writeRam(0x24);
            try self.turnOn();
        }

        pub fn refreshBase(self: *Self) Error!void {
            try self.writeRam(0x24);
            try self.writeRam(0x26);
            try self.turnOn();
        }

        pub fn refreshPartial(self: *Self) Error!void {
            try self.hal.gpioSet(pin_rst, false);
            self.hal.delayUs(1_000);
            try self.hal.gpioSet(pin_rst, true);

            try self.command(0x3C);
            try self.data(0x80);
            try self.command(0x01);
            try self.data(0xF9);
            try self.data(0x00);
            try self.data(0x00);
            try self.command(0x11);
            try self.data(0x03);

            try self.writeRam(0x24);
            try self.turnOnPartial();
        }

        pub fn sleep(self: *Self) Error!void {
            try self.command(0x10);
            try self.data(0x01);
            self.hal.delayUs(100_000);
        }
    };
}
