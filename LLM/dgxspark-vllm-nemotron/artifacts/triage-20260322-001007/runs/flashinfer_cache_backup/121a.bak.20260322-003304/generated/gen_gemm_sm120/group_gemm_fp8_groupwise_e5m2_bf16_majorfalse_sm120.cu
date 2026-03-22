/*
 * Copyright (c) 2025 by FlashInfer team.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *   http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
#include <flashinfer/gemm/group_gemm_fp8_groupwise_sm120.cuh>

using namespace flashinfer;
using namespace flashinfer::group_gemm;

namespace flashinfer {
namespace group_gemm {

// SM120 uses Cooperative schedule with fixed 128x128x128 tiles



template cudaError_t
CutlassFP8GroupwiseScaledGroupGEMMSM120<
    1, 128, 128,
    false,
    cutlass::float_e5m2_t,
    cutlass::bfloat16_t>(
        void* int_buffer, size_t int_buffer_size_in_bytes,
        void* float_buffer, size_t float_buffer_size_in_bytes,
        cutlass::float_e5m2_t* A, cutlass::float_e5m2_t* B, float* SFA, float* SFB, cutlass::bfloat16_t* D,
        int* m_indptr, int max_m, int n, int k, int num_groups, cudaStream_t stream);





template cudaError_t
CutlassFP8GroupwiseScaledGroupGEMMSM120<
    128, 128, 128,
    false,
    cutlass::float_e5m2_t,
    cutlass::bfloat16_t>(
        void* int_buffer, size_t int_buffer_size_in_bytes,
        void* float_buffer, size_t float_buffer_size_in_bytes,
        cutlass::float_e5m2_t* A, cutlass::float_e5m2_t* B, float* SFA, float* SFB, cutlass::bfloat16_t* D,
        int* m_indptr, int max_m, int n, int k, int num_groups, cudaStream_t stream);




};  // namespace group_gemm
};  // namespace flashinfer