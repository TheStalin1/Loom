use windows::Wdk::Graphics::Direct3D::{
    D3DKMT_DEVICE_ERROR_REASON_GENERIC, D3DKMT_DEVICEEXECUTION_ACTIVE,
    D3DKMT_DEVICESTATE_EXECUTION, D3DKMT_GETDEVICESTATE, D3DKMT_MARKDEVICEASERROR,
    D3DKMTGetDeviceState, D3DKMTMarkDeviceAsError,
};

fn is_active(device: u32) -> bool {
    let mut state = D3DKMT_GETDEVICESTATE {
        hDevice: device,
        StateType: D3DKMT_DEVICESTATE_EXECUTION,
        ..Default::default()
    };
    unsafe {
        D3DKMTGetDeviceState(&mut state).is_ok()
            && state.Anonymous.ExecutionState == D3DKMT_DEVICEEXECUTION_ACTIVE
    }
}

pub fn lose_devices() -> usize {
    let handles = (1..4).flat_map(|kind: u32| (0..8_192).map(move |index| kind << 30 | index << 6));
    let mark = |device: &u32| {
        let error = D3DKMT_MARKDEVICEASERROR {
            hDevice: *device,
            Reason: D3DKMT_DEVICE_ERROR_REASON_GENERIC,
        };
        unsafe { D3DKMTMarkDeviceAsError(&error).is_ok() }
    };
    handles
        .filter(|device| is_active(*device))
        .filter(mark)
        .count()
}
