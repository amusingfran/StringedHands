//! Read-only queries to the CoreAudio HAL that cpal does not expose: which
//! device is the default output right now, its nominal sample rate, and its
//! real output latency (cpal 0.16 only guesses "one buffer").
//!
//! Nothing here changes any system setting.

/// What we know about the default output device at a point in time.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct OutputInfo {
    /// HAL object id (0 if unknown). Changes when the default output changes.
    pub device_id: u32,
    pub nominal_rate: f64,
    /// Frames between handing a buffer to the HAL and the sound leaving the
    /// device, excluding the I/O buffer itself: device latency + safety
    /// offset + stream latency.
    pub latency_frames: u32,
    pub buffer_frames: u32,
    pub bluetooth: bool,
}

#[cfg(target_os = "macos")]
mod imp {
    use super::OutputInfo;
    use std::ffi::c_void;

    #[repr(C)]
    struct Address {
        selector: u32,
        scope: u32,
        element: u32,
    }

    #[link(name = "CoreAudio", kind = "framework")]
    unsafe extern "C" {
        fn AudioObjectGetPropertyData(
            object: u32,
            address: *const Address,
            qualifier_size: u32,
            qualifier: *const c_void,
            data_size: *mut u32,
            data: *mut c_void,
        ) -> i32;
    }

    const fn fourcc(s: &[u8; 4]) -> u32 {
        ((s[0] as u32) << 24) | ((s[1] as u32) << 16) | ((s[2] as u32) << 8) | s[3] as u32
    }

    const SYSTEM_OBJECT: u32 = 1;
    const SCOPE_GLOBAL: u32 = fourcc(b"glob");
    const SCOPE_OUTPUT: u32 = fourcc(b"outp");
    const DEFAULT_OUTPUT: u32 = fourcc(b"dOut");
    const NOMINAL_RATE: u32 = fourcc(b"nsrt");
    const LATENCY: u32 = fourcc(b"ltnc");
    const SAFETY_OFFSET: u32 = fourcc(b"saft");
    const BUFFER_FRAMES: u32 = fourcc(b"fsiz");
    const STREAMS: u32 = fourcc(b"stm#");
    const TRANSPORT: u32 = fourcc(b"tran");
    const BLUETOOTH: u32 = fourcc(b"blue");
    const BLUETOOTH_LE: u32 = fourcc(b"blea");

    fn get<T: Copy + Default>(object: u32, selector: u32, scope: u32) -> Option<T> {
        let addr = Address { selector, scope, element: 0 };
        let mut value = T::default();
        let mut size = std::mem::size_of::<T>() as u32;
        // SAFETY: `value` is a plain-old-data buffer of exactly `size` bytes
        // and the HAL writes at most `size` bytes into it.
        let status = unsafe {
            AudioObjectGetPropertyData(
                object,
                &addr,
                0,
                std::ptr::null(),
                &mut size,
                (&mut value as *mut T).cast(),
            )
        };
        (status == 0 && size as usize == std::mem::size_of::<T>()).then_some(value)
    }

    pub fn default_output() -> OutputInfo {
        let Some(device_id) = get::<u32>(SYSTEM_OBJECT, DEFAULT_OUTPUT, SCOPE_GLOBAL) else {
            return OutputInfo::default();
        };
        if device_id == 0 {
            return OutputInfo::default();
        }
        let nominal_rate = get::<f64>(device_id, NOMINAL_RATE, SCOPE_GLOBAL).unwrap_or(0.0);
        let device = get::<u32>(device_id, LATENCY, SCOPE_OUTPUT).unwrap_or(0);
        let safety = get::<u32>(device_id, SAFETY_OFFSET, SCOPE_OUTPUT).unwrap_or(0);
        let buffer_frames = get::<u32>(device_id, BUFFER_FRAMES, SCOPE_GLOBAL).unwrap_or(0);
        // First output stream only: asking for a single id returns the first.
        let stream = get::<u32>(device_id, STREAMS, SCOPE_OUTPUT)
            .and_then(|id| get::<u32>(id, LATENCY, SCOPE_GLOBAL))
            .unwrap_or(0);
        let transport = get::<u32>(device_id, TRANSPORT, SCOPE_GLOBAL).unwrap_or(0);
        OutputInfo {
            device_id,
            nominal_rate,
            latency_frames: device.saturating_add(safety).saturating_add(stream),
            buffer_frames,
            bluetooth: transport == BLUETOOTH || transport == BLUETOOTH_LE,
        }
    }
}

#[cfg(not(target_os = "macos"))]
mod imp {
    pub fn default_output() -> super::OutputInfo {
        super::OutputInfo::default()
    }
}

/// Current default output device (all zeros if it cannot be queried).
pub fn default_output() -> OutputInfo {
    imp::default_output()
}
