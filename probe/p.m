#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
int main(){ @autoreleasepool{ id<MTLDevice> d=MTLCreateSystemDefaultDevice(); if(!d){puts("NO DEVICE");return 0;}
 printf("%s maxbuf %.1f GB work %.1f GB unified %d threads %lu tgmem %lu\n",d.name.UTF8String,d.maxBufferLength/1e9,d.recommendedMaxWorkingSetSize/1e9,d.hasUnifiedMemory,(unsigned long)d.maxThreadsPerThreadgroup.width,(unsigned long)d.maxThreadgroupMemoryLength);
 for(int f=1001;f<=1010;f++) printf("apple%d %d ",f-1000,[d supportsFamily:(MTLGPUFamily)f]); puts("");
 NSError*e=nil; id<MTLLibrary> l=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal; kernel void s(device float*x[[buffer(0)]],device float*y[[buffer(1)]],uint i[[thread_position_in_grid]],uint w[[threads_per_simdgroup]]){ float a=0; for(uint k=0;k<256;k++) a+=x[i*256+k]; y[i]=simd_sum(a)*0+a+w;}" options:nil error:&e]; if(!l){NSLog(@"%@",e);return 0;}
 id<MTLComputePipelineState> p=[d newComputePipelineStateWithFunction:[l newFunctionWithName:@"s"] error:&e]; if(!p){NSLog(@"%@",e);return 0;}
 size_t n=1<<20; id<MTLBuffer> x=[d newBufferWithLength:n*1024 options:0],y=[d newBufferWithLength:n*4 options:0]; memset(x.contents,0,n*1024);
 id<MTLCommandQueue> q=[d newCommandQueue];
 for(int r=0;r<4;r++){ id<MTLCommandBuffer> c=[q commandBuffer]; id<MTLComputeCommandEncoder> en=[c computeCommandEncoder]; [en setComputePipelineState:p]; [en setBuffer:x offset:0 atIndex:0]; [en setBuffer:y offset:0 atIndex:1]; [en dispatchThreads:MTLSizeMake(n,1,1) threadsPerThreadgroup:MTLSizeMake(32,1,1)]; [en endEncoding]; [c commit]; [c waitUntilCompleted]; printf("status %ld y0 %g  %.1f GB/s\n",(long)c.status,((float*)y.contents)[0],n*1024/(c.GPUEndTime-c.GPUStartTime)/1e9);} 
 double t=CFAbsoluteTimeGetCurrent(); for(int r=0;r<200;r++){ id<MTLCommandBuffer> c=[q commandBuffer]; id<MTLComputeCommandEncoder> en=[c computeCommandEncoder]; [en setComputePipelineState:p]; [en setBuffer:x offset:0 atIndex:0]; [en setBuffer:y offset:0 atIndex:1]; [en dispatchThreads:MTLSizeMake(32,1,1) threadsPerThreadgroup:MTLSizeMake(32,1,1)]; [en endEncoding]; [c commit]; [c waitUntilCompleted];} printf("round trip %.3f ms\n",(CFAbsoluteTimeGetCurrent()-t)*5);
}}
