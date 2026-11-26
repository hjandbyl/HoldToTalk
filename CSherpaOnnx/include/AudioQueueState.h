#ifndef HOLDTOTALK_AUDIO_QUEUE_STATE_H
#define HOLDTOTALK_AUDIO_QUEUE_STATE_H
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

// SPSC publication cursors for the preallocated Swift PCM pool. Supported on macOS 14.
// Producer publishes after copying PCM; consumer releases a slot only after processing it.
typedef struct {
    _Atomic(uint64_t) read;
    _Atomic(uint64_t) write;
    _Atomic(bool) failed;
    _Atomic(bool) closed;
} HTTAudioQueueState;
static inline void *HTTAudioQueueCreate(void) {
    HTTAudioQueueState *state = calloc(1, sizeof(HTTAudioQueueState));
    if (state) {
        atomic_init(&state->read, 0);
        atomic_init(&state->write, 0);
        atomic_init(&state->failed, false);
        atomic_init(&state->closed, false);
    }
    return state;
}
static inline void HTTAudioQueueDestroy(void *state) { free(state); }
static inline uint64_t HTTAudioQueueRead(void *state) {
    return atomic_load_explicit(&((HTTAudioQueueState *)state)->read, memory_order_acquire);
}
static inline uint64_t HTTAudioQueueWrite(void *state) {
    return atomic_load_explicit(&((HTTAudioQueueState *)state)->write, memory_order_acquire);
}
static inline void HTTAudioQueuePublish(void *state, uint64_t value) {
    atomic_store_explicit(&((HTTAudioQueueState *)state)->write, value, memory_order_release);
}
static inline void HTTAudioQueueRelease(void *state, uint64_t value) {
    atomic_store_explicit(&((HTTAudioQueueState *)state)->read, value, memory_order_release);
}
static inline bool HTTAudioQueueFail(void *state) {
    return !atomic_exchange_explicit(&((HTTAudioQueueState *)state)->failed, true, memory_order_relaxed);
}
static inline bool HTTAudioQueueFailed(void *state) {
    return atomic_load_explicit(&((HTTAudioQueueState *)state)->failed, memory_order_relaxed);
}
static inline bool HTTAudioQueueClosed(void *state) {
    return atomic_load_explicit(&((HTTAudioQueueState *)state)->closed, memory_order_relaxed);
}
static inline void HTTAudioQueueClose(void *state) {
    atomic_store_explicit(&((HTTAudioQueueState *)state)->closed, true, memory_order_relaxed);
}

// A stopped HAL unit can be rebound only after all callbacks from its previous
// session have returned. The realtime side never takes a lock or waits.
typedef struct {
    _Atomic(uint64_t) callbacks; // Low bit: closed; remaining bits: readers * 2.
    _Atomic(bool) failed;
} HTTAudioCallbackGate;
static inline void *HTTAudioCallbackGateCreate(void) {
    HTTAudioCallbackGate *gate = calloc(1, sizeof(HTTAudioCallbackGate));
    if (gate) {
        atomic_init(&gate->callbacks, 1);
        atomic_init(&gate->failed, false);
    }
    return gate;
}
static inline void HTTAudioCallbackGateDestroy(void *gate) { free(gate); }
static inline bool HTTAudioCallbackEnter(void *pointer) {
    HTTAudioCallbackGate *gate = pointer;
    uint64_t previous = atomic_fetch_add_explicit(&gate->callbacks, 2, memory_order_acq_rel);
    if (!(previous & 1)) return true;
    atomic_fetch_sub_explicit(&gate->callbacks, 2, memory_order_release);
    return false;
}
static inline void HTTAudioCallbackLeave(void *pointer) {
    atomic_fetch_sub_explicit(&((HTTAudioCallbackGate *)pointer)->callbacks, 2, memory_order_release);
}
static inline void HTTAudioCallbackClose(void *pointer) {
    atomic_fetch_or_explicit(&((HTTAudioCallbackGate *)pointer)->callbacks, 1, memory_order_acq_rel);
}
static inline bool HTTAudioCallbackDrained(void *pointer) {
    return atomic_load_explicit(&((HTTAudioCallbackGate *)pointer)->callbacks, memory_order_acquire) == 1;
}
static inline bool HTTAudioCallbackTryOpen(void *pointer) {
    uint64_t closed = 1;
    return atomic_compare_exchange_strong_explicit(&((HTTAudioCallbackGate *)pointer)->callbacks,
        &closed, 0, memory_order_acq_rel, memory_order_acquire);
}
static inline void HTTAudioCallbackSetFailed(void *pointer, bool failed) {
    atomic_store_explicit(&((HTTAudioCallbackGate *)pointer)->failed, failed, memory_order_relaxed);
}
static inline bool HTTAudioCallbackFailed(void *pointer) {
    return atomic_load_explicit(&((HTTAudioCallbackGate *)pointer)->failed, memory_order_relaxed);
}
#endif
