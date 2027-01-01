package toolbox

import (
    "context"
    "sync"
    "time"
)

type nativeSpeedTask struct {
    id string
    cancel context.CancelFunc
    done chan struct{}
}

var nativeSpeedTasks struct {
    sync.Mutex
    active *nativeSpeedTask
}

// A replacement task cannot start until the previous task has actually exited.
func beginNativeSpeedTest(id string) (context.Context, func(), bool) {
    nativeSpeedTasks.Lock()
    defer nativeSpeedTasks.Unlock()
    if nativeSpeedTasks.active != nil {
        return nil, nil, false
    }
    ctx, cancel := context.WithCancel(context.Background())
    task := &nativeSpeedTask{id: id, cancel: cancel, done: make(chan struct{})}
    nativeSpeedTasks.active = task
    var once sync.Once
    finish := func() {
        once.Do(func() {
            cancel()
            nativeSpeedTasks.Lock()
            if nativeSpeedTasks.active == task { nativeSpeedTasks.active = nil }
            close(task.done)
            nativeSpeedTasks.Unlock()
        })
    }
    return ctx, finish, true
}

// Task IDs prevent a delayed cancellation from killing a newer request.
func HandleCancelSpeedTestTask(id string) bool {
    nativeSpeedTasks.Lock()
    task := nativeSpeedTasks.active
    if task == nil {
        nativeSpeedTasks.Unlock()
        if id == "" { return HandleCancelSpeedTest() }
        return true
    }
    if task.id != id { nativeSpeedTasks.Unlock(); return false }
    task.cancel()
    nativeSpeedTasks.Unlock()
    select {
    case <-task.done:
        return true
    case <-time.After(20 * time.Second):
        return false
    }
}
