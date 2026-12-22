#include "../../native/call_media/video_frame_dimensions.h"
#include <cassert>
int main() {
  navo::DirectVideoDimensions sizes;
  // No texture/renderer is involved in announcing a first valid frame.
  auto first = sizes.Observe(1, false, 640,480,90,640*480*3/2);
  assert(first && first->width == 480 && first->height == 640);
  assert(!sizes.Observe(1,false,640,480,90,640*480*3/2));
  assert(sizes.Observe(1,true,640,480,0,640*480*3/2));
  assert(!sizes.Observe(1,true,640,480,0,640*480*3/2));
  sizes.ResetLocal(1);
  assert(sizes.Observe(1,true,640,480,0,640*480*3/2));
  assert(sizes.Observe(1,false,1280,720,0,1280*720*3/2));
  assert(sizes.Observe(2,false,1280,720,0,1280*720*3/2));
  assert(!sizes.SetRemoteActive(2, false, true));
  assert(!sizes.SetRemoteActive(2, true, true));
  assert(!sizes.SetRemoteActive(2, false, false));  // screen still active
  assert(sizes.SetRemoteActive(2, true, false));
  assert(!sizes.AcceptsRemote(2));
  assert(!sizes.Observe(2,false,1280,720,0,1280*720*3/2));
  assert(!sizes.SetRemoteActive(2, false, true));
  assert(sizes.Observe(2,false,1280,720,0,1280*720*3/2));
  assert(!sizes.Observe(2,false,640,480,0,1));
  assert(!sizes.Observe(2,false,641,480,0,641*480*3/2));
  assert(!sizes.Observe(2,false,640,480,33,640*480*3/2));
}
