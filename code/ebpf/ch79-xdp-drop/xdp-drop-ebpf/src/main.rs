//! 커널 안에서 실행되는 XDP 프로그램. 차단 목록에 있는 출발지 IPv4를 드라이버 단계에서 버린다.
#![no_std]
#![no_main]

use aya_ebpf::{
    bindings::xdp_action,
    macros::{map, xdp},
    maps::{HashMap, PerCpuArray},
    programs::XdpContext,
};
use core::mem;

/// 사용자 공간이 채우는 차단 목록: 키 = 출발지 IPv4(네트워크 순서), 값 = 예약
#[map]
static BLOCKLIST: HashMap<u32, u32> = HashMap::with_max_entries(4096, 0);

/// CPU별 카운터: [0]=pass, [1]=drop — 잠금 없이 증가시킨다
#[map]
static COUNTERS: PerCpuArray<u64> = PerCpuArray::with_max_entries(2, 0);

#[xdp]
pub fn xdp_drop(ctx: XdpContext) -> u32 {
    match try_xdp_drop(&ctx) {
        Ok(a) => a,
        Err(()) => xdp_action::XDP_ABORTED,
    }
}

/// 검증기를 통과하려면 모든 포인터 접근 앞에 data_end 경계 검사가 있어야 한다.
#[inline(always)]
fn ptr_at<T>(ctx: &XdpContext, off: usize) -> Result<*const T, ()> {
    let start = ctx.data();
    let end = ctx.data_end();
    if start + off + mem::size_of::<T>() > end {
        return Err(());
    }
    Ok((start + off) as *const T)
}

fn bump(idx: u32) {
    if let Some(c) = COUNTERS.get_ptr_mut(idx) {
        unsafe { *c += 1 };
    }
}

fn try_xdp_drop(ctx: &XdpContext) -> Result<u32, ()> {
    let ethertype = u16::from_be(unsafe { *ptr_at::<u16>(ctx, 12)? });
    if ethertype != ch79_xdpcommon::ETH_P_IPV4 {
        return Ok(xdp_action::XDP_PASS);
    }
    let src = unsafe { *ptr_at::<u32>(ctx, ch79_xdpcommon::ETH_HDR_LEN + 12)? };
    if unsafe { BLOCKLIST.get(&src) }.is_some() {
        bump(1);
        return Ok(xdp_action::XDP_DROP);
    }
    bump(0);
    Ok(xdp_action::XDP_PASS)
}

#[panic_handler]
fn panic(_: &core::panic::PanicInfo) -> ! {
    loop {}
}
