package core

import (
	"context"
	"strings"
	"testing"
)

func TestModuleLiveRoomWithoutCapabilityDeclaration(t *testing.T) {
	directory := writeTestModule(t, `{"id":"livetest","name":"直播测试","runtime":"js","api":1,"adult":false}`, `
module.exports = {
  liveRoom(drama) {
    return {
      live: true,
      title: "测试主播",
      roomId: "room-" + String(drama.sourceId || drama.id),
      appId: "app1",
      hostUid: "host1",
      debuggable: true,
    };
  },
  liveAssertion(origin) {
    return { appId: "app1", assertion: "signed:" + origin, expiresIn: 60 };
  },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	p := module.provider(&moduleTestHost{})
	// 不声明 capability 也能用：老版本 App 不会因为未知 capability 拒装模块。
	live, ok := p.(LiveProvider)
	if !ok {
		t.Fatal("jsProvider should implement LiveProvider")
	}
	ctx := context.Background()
	room, err := live.LiveRoom(ctx, LibraryDrama{
		ID: "livetest:creator:42", Source: "livetest", SourceID: "creator:42", Title: "主播",
	})
	if err != nil {
		t.Fatal(err)
	}
	if !room.Live || room.Title != "测试主播" || room.RoomID != "room-creator:42" ||
		room.AppID != "app1" || room.HostUID != "host1" || !room.Debuggable {
		t.Fatalf("room = %+v", room)
	}
	assertion, err := live.LiveAssertion(ctx, "https://gudike.com")
	if err != nil {
		t.Fatal(err)
	}
	if assertion.AppID != "app1" || assertion.Assertion != "signed:https://gudike.com" || assertion.ExpiresIn != 60 {
		t.Fatalf("assertion = %+v", assertion)
	}
}

func TestModuleLiveAssertionValidation(t *testing.T) {
	directory := writeTestModule(t, `{"id":"livebad","name":"直播断言测试","runtime":"js","api":1,"adult":false}`, `
module.exports = {
  liveRoom() { return { live: false, reason: "主播当前未开播" }; },
  liveAssertion() { return { appId: "app1", assertion: "", expiresIn: 0 }; },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	live := module.provider(&moduleTestHost{}).(LiveProvider)
	room, err := live.LiveRoom(context.Background(), LibraryDrama{})
	if err != nil || room.Live || !strings.Contains(room.Reason, "未开播") {
		t.Fatalf("room = %+v, err = %v", room, err)
	}
	if _, err := live.LiveAssertion(context.Background(), "https://gudike.com"); err == nil ||
		!strings.Contains(err.Error(), "有效") {
		t.Fatalf("invalid assertion should fail, err = %v", err)
	}
}
