package toolbox

import (
    "context"
    "encoding/json"
    "io"
    "net/http"
    "net/http/httptest"
    "sync/atomic"
    "testing"
    "time"
)

func TestCustomSpeedTaskDoesNotReplaceAnActiveTask(t *testing.T) {
    ctx, finish, ok := beginNativeSpeedTest("first")
    if !ok { t.Fatal("cannot acquire idle tester") }
    defer finish()
    if _, _, ok := beginNativeSpeedTest("second"); ok { t.Fatal("overlapping task accepted") }
    if HandleCancelSpeedTestTask("stale") { t.Fatal("stale cancellation accepted") }
    if ctx.Err() != nil { t.Fatal("stale cancellation stopped active task") }
    var result SpeedTestState
    if err := json.Unmarshal([]byte(HandleStartSpeedTest(`{"task-id":"second"}`)), &result); err != nil { t.Fatal(err) }
    if result.Error != "busy" || result.TaskID != "second" { t.Fatalf("wrong busy result: %+v", result) }
}

func TestCustomSpeedCancellationWaitsForExit(t *testing.T) {
    ctx, finish, ok := beginNativeSpeedTest("first")
    if !ok { t.Fatal("cannot acquire tester") }
    defer finish()
    cancelled := make(chan bool, 1)
    go func(){ cancelled <- HandleCancelSpeedTestTask("first") }()
    select { case <-ctx.Done(): case <-time.After(time.Second): t.Fatal("context not cancelled") }
    select { case <-cancelled: t.Fatal("acknowledged before exit"); default: }
    if _, _, ok := beginNativeSpeedTest("second"); ok { t.Fatal("tester reused before exit") }
    finish()
    if !<-cancelled { t.Fatal("cancellation not acknowledged") }
    next, finishNext, ok := beginNativeSpeedTest("second")
    if !ok { t.Fatal("tester did not become available") }
    defer finishNext()
    HandleCancelSpeedTestTask("first")
    if next.Err() != nil { t.Fatal("old cancellation killed new task") }
}

func customSpeedTester(t *testing.T, downloadOnly bool, uploads *atomic.Int64) *speedTester {
    t.Helper()
    server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
        switch r.URL.Path {
        case "/latency":
            w.WriteHeader(http.StatusOK)
        case "/download":
            chunk := make([]byte, 32*1024)
            for r.Context().Err() == nil {
                if _, err := w.Write(chunk); err != nil { return }
                if f, ok := w.(http.Flusher); ok { f.Flush() }
            }
        case "/upload":
            uploads.Add(1)
            _, _ = io.Copy(io.Discard, r.Body)
        default:
            http.NotFound(w, r)
        }
    }))
    t.Cleanup(server.Close)
    tester := newSpeedTester(SpeedTestParams{TaskID: "test-request", Duration: 1, Streams: 1, DownloadOnly: downloadOnly}, true)
    tester.prepare = func(context.Context, *speedTester)(*speedTestTarget,error) {
        return &speedTestTarget{latencyURL: server.URL+"/latency", downloadURL: server.URL+"/download", uploadURL: server.URL+"/upload", server: &SpeedTestServer{Ip: "127.0.0.1"}}, nil
    }
    return tester
}

func TestCustomSpeedDownloadOnlyNeverStartsUpload(t *testing.T) {
    var uploads atomic.Int64
    tester := customSpeedTester(t,true,&uploads)
    var uploadPhase atomic.Bool
    tester.run(context.Background(),func(s SpeedTestState){ if s.Phase == speedTestPhaseUpload { uploadPhase.Store(true) } })
    state := tester.snapshot()
    if uploads.Load() != 0 || uploadPhase.Load() { t.Fatal("download-only entered upload") }
    if state.Error != "" || state.Phase != speedTestPhaseDone || state.Download <= 0 || state.Upload != 0 { t.Fatalf("unexpected result %+v",state) }
    if state.TaskID != "test-request" { t.Fatal("request ID was lost") }
}

func TestCustomSpeedFullModeStillUploads(t *testing.T) {
    var uploads atomic.Int64
    tester := customSpeedTester(t,false,&uploads)
    tester.run(context.Background(),func(SpeedTestState){})
    if uploads.Load() == 0 { t.Fatal("full test no longer uploads") }
    if s:=tester.snapshot(); s.Error != "" || s.Download <= 0 || s.Upload <= 0 { t.Fatalf("full test regressed %+v",s) }
}
