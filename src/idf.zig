const std = @import("std");

extern fn gpio_set_direction(pin: c_int, mode: c_int) callconv(.c) EspErr;
extern fn gpio_set_level(pin: c_int, level: c_uint) callconv(.c) EspErr;
extern fn gpio_get_level(pin: c_int) callconv(.c) c_int;
extern fn gpio_pullup_dis(pin: c_int) callconv(.c) EspErr;
extern fn gpio_pullup_en(pin: c_int) callconv(.c) EspErr;
extern fn gpio_pulldown_dis(pin: c_int) callconv(.c) EspErr;
extern fn gpio_intr_disable(pin: c_int) callconv(.c) EspErr;
extern fn spi_bus_initialize(
    host: c_int,
    bus_config: *const SpiBusConfig,
    dma_channel: c_int,
) callconv(.c) EspErr;
extern fn spi_bus_free(host: c_int) callconv(.c) EspErr;
extern fn spi_bus_add_device(
    host: c_int,
    device_config: *const SpiDeviceConfig,
    handle: *?*SpiDevice,
) callconv(.c) EspErr;
extern fn spi_device_polling_transmit(
    handle: *SpiDevice,
    transaction: *SpiTransaction,
) callconv(.c) EspErr;
extern fn esp_rom_delay_us(us: u32) callconv(.c) void;
extern fn esp_timer_get_time() callconv(.c) i64;
extern fn vTaskDelay(ticks: u32) callconv(.c) void;
extern fn esp_log_write(
    level: c_uint,
    tag: [*:0]const u8,
    format: [*:0]const u8,
    ...,
) callconv(.c) void;

const EspErr = i32;
const esp_ok: EspErr = 0;

const gpio_mode_input: c_int = 1;
const gpio_mode_output: c_int = 2;
const spi3_host: c_int = 2;
const spi_dma_ch_auto: c_int = 3;
const spi_device_no_dummy: u32 = 1 << 6;
const spi_trans_use_txdata: u32 = 1 << 3;

const SpiDevice = opaque {};

const SpiBusConfig = extern struct {
    mosi_io_num: c_int = -1,
    miso_io_num: c_int = -1,
    sclk_io_num: c_int = -1,
    quadwp_io_num: c_int = -1,
    quadhd_io_num: c_int = -1,
    data4_io_num: c_int = -1,
    data5_io_num: c_int = -1,
    data6_io_num: c_int = -1,
    data7_io_num: c_int = -1,
    data_io_default_level: bool = false,
    max_transfer_sz: c_int = 0,
    flags: u32 = 0,
    isr_cpu_id: c_int = 0,
    intr_flags: c_int = 0,
};

const SpiDeviceConfig = extern struct {
    command_bits: u8 = 0,
    address_bits: u8 = 0,
    dummy_bits: u8 = 0,
    mode: u8 = 0,
    clock_source: c_int = 0,
    duty_cycle_pos: u16 = 0,
    cs_ena_pretrans: u16 = 0,
    cs_ena_posttrans: u8 = 0,
    clock_speed_hz: c_int = 0,
    input_delay_ns: c_int = 0,
    sample_point: c_int = 0,
    spics_io_num: c_int = -1,
    flags: u32 = 0,
    queue_size: c_int = 0,
    pre_cb: ?*const anyopaque = null,
    post_cb: ?*const anyopaque = null,
};

const SpiTx = extern union {
    buffer: ?*const anyopaque,
    data: [4]u8,
};

const SpiRx = extern union {
    buffer: ?*anyopaque,
    data: [4]u8,
};

const SpiTransaction = extern struct {
    flags: u32 = 0,
    cmd: u16 = 0,
    addr: u64 = 0,
    length: usize = 0,
    rxlength: usize = 0,
    override_freq_hz: u32 = 0,
    user: ?*anyopaque = null,
    tx: SpiTx = .{ .buffer = null },
    rx: SpiRx = .{ .buffer = null },
};

comptime {
    if (@sizeOf(usize) == 4) {
        if (@sizeOf(SpiBusConfig) != 56 or
            @offsetOf(SpiBusConfig, "mosi_io_num") != 0 or
            @offsetOf(SpiBusConfig, "sclk_io_num") != 8 or
            @offsetOf(SpiBusConfig, "data_io_default_level") != 36 or
            @offsetOf(SpiBusConfig, "max_transfer_sz") != 40 or
            @offsetOf(SpiBusConfig, "intr_flags") != 52)
        {
            @compileError("unexpected spi_bus_config_t ABI");
        }
        if (@sizeOf(SpiDeviceConfig) != 48 or
            @offsetOf(SpiDeviceConfig, "clock_source") != 4 or
            @offsetOf(SpiDeviceConfig, "clock_speed_hz") != 16 or
            @offsetOf(SpiDeviceConfig, "flags") != 32 or
            @offsetOf(SpiDeviceConfig, "pre_cb") != 40)
        {
            @compileError("unexpected spi_device_interface_config_t ABI");
        }
        if (@sizeOf(SpiTransaction) != 40 or
            @offsetOf(SpiTransaction, "addr") != 8 or
            @offsetOf(SpiTransaction, "length") != 16 or
            @offsetOf(SpiTransaction, "user") != 28 or
            @offsetOf(SpiTransaction, "tx") != 32 or
            @offsetOf(SpiTransaction, "rx") != 36)
        {
            @compileError("unexpected spi_transaction_t ABI");
        }
    }
}

pub const PlatformError = error{
    InvalidPin,
    InvalidSpiTransferSize,
    SpiAlreadyInitialized,
    SpiNotInitialized,
    GpioSetDirectionFailed,
    GpioSetLevelFailed,
    GpioDisablePullupFailed,
    GpioEnablePullupFailed,
    GpioDisablePulldownFailed,
    GpioDisableInterruptFailed,
    SpiBusInitializeFailed,
    SpiBusAddDeviceFailed,
    SpiBusFreeFailed,
    SpiTransmitFailed,
};

pub const LogLevel = enum(c_uint) {
    err = 1,
    warn = 2,
    info = 3,
    debug = 4,
};

pub const Hal = struct {
    pub const Error = PlatformError;

    spi_device: ?*SpiDevice = null,

    pub fn gpioOutput(_: *Hal, mask: u64) Error!void {
        try configurePins(mask, gpio_mode_output, .none);
    }

    pub fn gpioInputPullup(_: *Hal, mask: u64) Error!void {
        try configurePins(mask, gpio_mode_input, .up);
    }

    pub fn gpioSet(_: *Hal, pin: c_int, high: bool) Error!void {
        if (!validPin(pin)) return error.InvalidPin;
        try expectOk(
            gpio_set_level(pin, @intFromBool(high)),
            error.GpioSetLevelFailed,
        );
    }

    pub fn gpioGet(_: *Hal, pin: c_int) bool {
        return gpio_get_level(pin) != 0;
    }

    pub fn spiInit(self: *Hal, sck: c_int, mosi: c_int, max_transfer_size: usize) Error!void {
        try self.initSpi(sck, mosi, max_transfer_size);
    }

    pub fn spiTx(self: *Hal, bytes: []const u8) Error!void {
        try self.transmitSpi(bytes);
    }

    pub fn delayUs(_: *Hal, us: u32) void {
        esp_rom_delay_us(us);
    }

    pub fn yieldTick(_: *Hal) void {
        vTaskDelay(1);
    }

    pub fn nowUs(_: *Hal) i64 {
        return esp_timer_get_time();
    }

    fn initSpi(self: *Hal, sck: c_int, mosi: c_int, max_transfer_size: usize) PlatformError!void {
        if (!validPin(sck) or !validPin(mosi)) return error.InvalidPin;
        if (max_transfer_size == 0 or max_transfer_size > std.math.maxInt(c_int)) {
            return error.InvalidSpiTransferSize;
        }
        if (self.spi_device != null) return error.SpiAlreadyInitialized;

        var bus: SpiBusConfig = .{
            .mosi_io_num = mosi,
            .sclk_io_num = sck,
            .max_transfer_sz = @intCast(max_transfer_size),
        };
        try expectOk(
            spi_bus_initialize(spi3_host, &bus, spi_dma_ch_auto),
            error.SpiBusInitializeFailed,
        );

        var device: SpiDeviceConfig = .{
            .clock_speed_hz = 4 * 1000 * 1000,
            .flags = spi_device_no_dummy,
            .queue_size = 1,
        };
        const add_result = spi_bus_add_device(spi3_host, &device, &self.spi_device);
        if (add_result != esp_ok) {
            logEspError(error.SpiBusAddDeviceFailed, add_result);
            self.spi_device = null;
            const cleanup_result = spi_bus_free(spi3_host);
            if (cleanup_result != esp_ok) {
                logEspError(error.SpiBusFreeFailed, cleanup_result);
                return error.SpiBusFreeFailed;
            }
            return error.SpiBusAddDeviceFailed;
        }
        if (self.spi_device == null) {
            const cleanup_result = spi_bus_free(spi3_host);
            if (cleanup_result != esp_ok) {
                logEspError(error.SpiBusFreeFailed, cleanup_result);
                return error.SpiBusFreeFailed;
            }
            return error.SpiBusAddDeviceFailed;
        }
    }

    fn transmitSpi(self: *Hal, bytes: []const u8) PlatformError!void {
        const handle = self.spi_device orelse return error.SpiNotInitialized;
        if (bytes.len == 0 or bytes.len > std.math.maxInt(usize) / 8) {
            return error.InvalidSpiTransferSize;
        }

        var transaction: SpiTransaction = .{ .length = bytes.len * 8 };
        if (bytes.len <= transaction.tx.data.len) {
            transaction.flags = spi_trans_use_txdata;
            transaction.tx = .{ .data = @splat(0) };
            @memcpy(transaction.tx.data[0..bytes.len], bytes);
        } else {
            transaction.tx = .{ .buffer = bytes.ptr };
        }
        try expectOk(
            spi_device_polling_transmit(handle, &transaction),
            error.SpiTransmitFailed,
        );
    }
};

pub fn log(level: LogLevel, tag: [*:0]const u8, message: []const u8) void {
    const length: c_int = @intCast(@min(message.len, std.math.maxInt(c_int)));
    esp_log_write(@intFromEnum(level), tag, "%.*s", length, message.ptr);
}

pub fn logInfo(tag: [*:0]const u8, message: []const u8) void {
    log(.info, tag, message);
}

pub fn logError(tag: [*:0]const u8, message: []const u8) void {
    log(.err, tag, message);
}

const Pull = enum {
    none,
    up,
};

fn configurePins(mask: u64, mode: c_int, pull: Pull) PlatformError!void {
    if (mask >> 40 != 0) return error.InvalidPin;

    var pin: u6 = 0;
    while (pin < 40) : (pin += 1) {
        if (mask & (@as(u64, 1) << pin) == 0) continue;

        const gpio: c_int = @intCast(pin);
        try expectOk(gpio_set_direction(gpio, mode), error.GpioSetDirectionFailed);
        try expectOk(gpio_pullup_dis(gpio), error.GpioDisablePullupFailed);
        try expectOk(gpio_pulldown_dis(gpio), error.GpioDisablePulldownFailed);
        if (pull == .up) {
            try expectOk(gpio_pullup_en(gpio), error.GpioEnablePullupFailed);
        }
        try expectOk(gpio_intr_disable(gpio), error.GpioDisableInterruptFailed);
    }
}

fn expectOk(code: EspErr, failure: PlatformError) PlatformError!void {
    if (code == esp_ok) return;
    logEspError(failure, code);
    return failure;
}

fn logEspError(failure: PlatformError, code: EspErr) void {
    const name = @errorName(failure);
    esp_log_write(
        @intFromEnum(LogLevel.err),
        "idf",
        "%.*s: esp_err=0x%x",
        @as(c_int, @intCast(name.len)),
        name.ptr,
        @as(u32, @bitCast(code)),
    );
}

fn validPin(pin: c_int) bool {
    return pin >= 0 and pin < 40;
}
