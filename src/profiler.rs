use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

const RING_SLOTS: usize = 4;

#[derive(Clone, Copy, Default)]
pub struct TelemetrySnapshot {
    pub gpu_us: f64,
    pub query_count: u64,
    pub mqueries_per_sec: f64,
}

pub struct GpuProfiler {
    supports_timestamps: bool,
    timestamp_period_ns: f64,
    query_set: Option<wgpu::QuerySet>,
    resolve_buffer: Option<wgpu::Buffer>,
    readback_ring: Vec<Arc<wgpu::Buffer>>,
    counter_buffer: wgpu::Buffer,
    counter_readback_ring: Vec<Arc<wgpu::Buffer>>,
    slot: usize,
    in_flight: VecDeque<usize>,
    shared: Arc<Mutex<TelemetrySnapshot>>,
    slot_busy: Vec<Arc<std::sync::atomic::AtomicBool>>,
    pub last_gpu_us: f64,
    pub last_query_count: u64,
    pub last_mqueries_per_sec: f64,
}

impl GpuProfiler {
    pub fn new(device: &wgpu::Device, queue: &wgpu::Queue) -> Self {
        let supports_timestamps = device.features().contains(wgpu::Features::TIMESTAMP_QUERY);
        let timestamp_period_ns = queue.get_timestamp_period() as f64;

        let (query_set, resolve_buffer, readback_ring) = if supports_timestamps {
            let qs = device.create_query_set(&wgpu::QuerySetDescriptor {
                label: Some("pat_timestamp_queryset"),
                ty: wgpu::QueryType::Timestamp,
                count: 2,
            });
            let resolve = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("pat_timestamp_resolve"),
                size: 16,
                usage: wgpu::BufferUsages::QUERY_RESOLVE | wgpu::BufferUsages::COPY_SRC,
                mapped_at_creation: false,
            });
            let ring = (0..RING_SLOTS)
                .map(|i| {
                    Arc::new(device.create_buffer(&wgpu::BufferDescriptor {
                        label: Some(&format!("pat_timestamp_readback_{i}")),
                        size: 16,
                        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
                        mapped_at_creation: false,
                    }))
                })
                .collect();
            (Some(qs), Some(resolve), ring)
        } else {
            (None, None, Vec::new())
        };

        let counter_buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("pat_atomic_query_counter"),
            size: 16,
            usage: wgpu::BufferUsages::STORAGE
                | wgpu::BufferUsages::COPY_SRC
                | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let counter_readback_ring = (0..RING_SLOTS)
            .map(|i| {
                Arc::new(device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some(&format!("pat_counter_readback_{i}")),
                    size: 16,
                    usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
                    mapped_at_creation: false,
                }))
            })
            .collect();

        let slot_busy = (0..RING_SLOTS)
            .map(|_| Arc::new(std::sync::atomic::AtomicBool::new(false)))
            .collect();

        Self {
            supports_timestamps,
            timestamp_period_ns,
            query_set,
            resolve_buffer,
            readback_ring,
            counter_buffer,
            counter_readback_ring,
            slot: 0,
            in_flight: VecDeque::new(),
            shared: Arc::new(Mutex::new(TelemetrySnapshot::default())),
            slot_busy,
            last_gpu_us: 0.0,
            last_query_count: 0,
            last_mqueries_per_sec: 0.0,
        }
    }

    pub fn supports_timestamps(&self) -> bool {
        self.supports_timestamps
    }

    /// Returns atomic query counter buffer
    pub fn counter_buffer(&self) -> &wgpu::Buffer {
        &self.counter_buffer
    }

    pub fn reset_counter(&self, queue: &wgpu::Queue) {
        queue.write_buffer(&self.counter_buffer, 0, bytemuck::cast_slice(&[0u32; 4]));
    }

    pub fn compute_timestamp_writes(&self) -> Option<wgpu::ComputePassTimestampWrites<'_>> {
        self.query_set.as_ref().map(|qs| wgpu::ComputePassTimestampWrites {
            query_set: qs,
            beginning_of_pass_write_index: Some(0),
            end_of_pass_write_index: Some(1),
        })
    }

    pub fn compute_timestamp_begin(&self) -> Option<wgpu::ComputePassTimestampWrites<'_>> {
        self.query_set.as_ref().map(|qs| wgpu::ComputePassTimestampWrites {
            query_set: qs,
            beginning_of_pass_write_index: Some(0),
            end_of_pass_write_index: None,
        })
    }

    pub fn compute_timestamp_end(&self) -> Option<wgpu::ComputePassTimestampWrites<'_>> {
        self.query_set.as_ref().map(|qs| wgpu::ComputePassTimestampWrites {
            query_set: qs,
            beginning_of_pass_write_index: None,
            end_of_pass_write_index: Some(1),
        })
    }

    pub fn encode_resolve_and_copy(&mut self, encoder: &mut wgpu::CommandEncoder) -> Option<usize> {
        let s = self.slot;
        if self.slot_busy[s].load(std::sync::atomic::Ordering::Acquire) {
            return None;
        }
        self.slot = (self.slot + 1) % RING_SLOTS;

        if let (Some(qs), Some(resolve)) = (&self.query_set, &self.resolve_buffer) {
            encoder.resolve_query_set(qs, 0..2, resolve, 0);
            encoder.copy_buffer_to_buffer(resolve, 0, &self.readback_ring[s], 0, 16);
        }
        encoder.copy_buffer_to_buffer(
            &self.counter_buffer,
            0,
            &self.counter_readback_ring[s],
            0,
            16,
        );
        self.in_flight.push_back(s);
        Some(s)
    }

    /// Schedule non-blocking async readback (safe on both native Vulkan and browser WASM).
    pub fn schedule_async_readback(&mut self, slot: usize) {
        use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
        let busy = self.slot_busy[slot].clone();
        if busy.swap(true, Ordering::AcqRel) {
            return;
        }
        let c_buf = self.counter_readback_ring[slot].clone();
        let shared = self.shared.clone();
        let supports_ts = self.supports_timestamps;
        let period_ns = self.timestamp_period_ns;

        if supports_ts {
            let t_buf = self.readback_ring[slot].clone();
            let done_parts = Arc::new(AtomicU32::new(0));
            let c_val = Arc::new(std::sync::atomic::AtomicU64::new(0));
            let t_val = Arc::new(Mutex::new(0.0f64));

            let done1 = done_parts.clone();
            let c_val1 = c_val.clone();
            let t_val1 = t_val.clone();
            let shared1 = shared.clone();
            let busy1 = busy.clone();
            let c_buf1 = c_buf.clone();
            c_buf.slice(..).map_async(wgpu::MapMode::Read, move |res| {
                if res.is_ok() {
                    if let Ok(view) = c_buf1.slice(..).get_mapped_range() {
                        let words: &[u32] = bytemuck::cast_slice(&view);
                        c_val1.store(words[0] as u64, Ordering::Release);
                    }
                    c_buf1.unmap();
                }
                if done1.fetch_add(1, Ordering::AcqRel) == 1 {
                    let count = c_val1.load(Ordering::Acquire);
                    let us = *t_val1.lock().unwrap();
                    let mut guard = shared1.lock().unwrap();
                    guard.gpu_us = us;
                    guard.query_count = count;
                    guard.mqueries_per_sec = if us > 0.0 { count as f64 / us } else { 0.0 };
                    busy1.store(false, Ordering::Release);
                }
            });

            let t_buf1 = t_buf.clone();
            t_buf.slice(..).map_async(wgpu::MapMode::Read, move |res| {
                if res.is_ok() {
                    if let Ok(view) = t_buf1.slice(..).get_mapped_range() {
                        let ticks: &[u64] = bytemuck::cast_slice(&view);
                        let delta = ticks[1].saturating_sub(ticks[0]);
                        let us = (delta as f64 * period_ns) / 1_000.0;
                        *t_val.lock().unwrap() = us;
                    }
                    t_buf1.unmap();
                }
                if done_parts.fetch_add(1, Ordering::AcqRel) == 1 {
                    let count = c_val.load(Ordering::Acquire);
                    let us = *t_val.lock().unwrap();
                    let mut guard = shared.lock().unwrap();
                    guard.gpu_us = us;
                    guard.query_count = count;
                    guard.mqueries_per_sec = if us > 0.0 { count as f64 / us } else { 0.0 };
                    busy.store(false, Ordering::Release);
                }
            });
        } else {
            let c_buf1 = c_buf.clone();
            c_buf.slice(..).map_async(wgpu::MapMode::Read, move |res| {
                if res.is_ok() {
                    if let Ok(view) = c_buf1.slice(..).get_mapped_range() {
                        let words: &[u32] = bytemuck::cast_slice(&view);
                        let count = words[0] as u64;
                        let mut guard = shared.lock().unwrap();
                        guard.query_count = count;
                    }
                    c_buf1.unmap();
                }
                busy.store(false, Ordering::Release);
            });
        }
        let _ = AtomicBool::new(false);
    }

    pub fn refresh_from_shared(&mut self) {
        if let Ok(guard) = self.shared.try_lock() {
            self.last_gpu_us = guard.gpu_us;
            self.last_query_count = guard.query_count;
            self.last_mqueries_per_sec = guard.mqueries_per_sec;
        }
    }

    /// Blocking readback for headless benchmarks and synchronous telemetry checks.
    #[cfg(not(target_arch = "wasm32"))]
    pub fn readback_blocking(&mut self, device: &wgpu::Device, slot: usize) -> (f64, u64) {
        self.schedule_async_readback(slot);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        self.refresh_from_shared();
        self.in_flight.retain(|&x| x != slot);
        (self.last_gpu_us, self.last_query_count)
    }

    /// Non-blocking poll for interactive loops (native + WASM).
    pub fn poll_nonblocking(&mut self, device: &wgpu::Device, maybe_slot: Option<usize>) {
        if let Some(slot) = maybe_slot {
            self.schedule_async_readback(slot);
        }
        #[cfg(not(target_arch = "wasm32"))]
        let _ = device.poll(wgpu::PollType::Poll);
        #[cfg(target_arch = "wasm32")]
        let _ = device;
        self.refresh_from_shared();
    }
}
