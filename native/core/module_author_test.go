package core

import (
	"context"
	"encoding/json"
	"testing"
)

func TestAuthorProfileAcceptsObjectAndLegacyNickname(t *testing.T) {
	var drama Drama
	raw := `{"id":"x","title":"t","author":{"id":123,"name":"作者甲","avatar":"https://example.invalid/a.jpg","bio":"简介","stats":[{"label":"关注","value":5},{"label":"粉丝","value":"12"}]}}`
	if err := json.Unmarshal([]byte(raw), &drama); err != nil {
		t.Fatal(err)
	}
	if drama.Author == nil || drama.Author.ID != "123" || drama.Author.Name != "作者甲" || len(drama.Author.Stats) != 2 || drama.Author.Stats[1].Value != "12" {
		t.Fatalf("author = %+v", drama.Author)
	}
	var legacy Drama
	if err := json.Unmarshal([]byte(`{"id":"x","title":"t","author":"旧昵称"}`), &legacy); err != nil {
		t.Fatal(err)
	}
	if legacy.Author == nil || legacy.Author.ID != "" || legacy.Author.Name != "旧昵称" {
		t.Fatalf("legacy author = %+v", legacy.Author)
	}
	normalized := NativeNormalize(legacy)
	if normalized.Author == nil || normalized.Author.ID != "" {
		t.Fatalf("legacy normalized author = %+v", normalized.Author)
	}
}

func TestJSProviderAuthorCapability(t *testing.T) {
	directory := writeTestModule(t, `{"id":"authortest","name":"作者测试","version":"1.0.0","runtime":"js","api":1,"adult":false,"hosts":["example.invalid"],"capabilities":["author"]}`, `
module.exports = {
  authorInfo(id) { return {id:id, name:"作者甲", avatar:"https://example.invalid/a.jpg", bio:"简介", stats:[{label:"帖子",value:2}]}; },
  authorPage(id, page) { return {items:[{id:host.dramaId("post:"+id+"-"+page), title:"帖子 "+page, author:{id:id,name:"作者甲"}}], hasMore:page < 2}; },
};`)
	module, err := readModule(directory)
	if err != nil {
		t.Fatal(err)
	}
	p := module.provider(&moduleTestHost{})
	author, ok := providerAs[AuthorProvider](p)
	if !ok {
		t.Fatal("declared author capability is missing")
	}
	profile, err := author.AuthorInfo(context.Background(), "u1")
	if err != nil || profile.ID != "u1" || profile.Name != "作者甲" || len(profile.Stats) != 1 {
		t.Fatalf("profile = %+v, err = %v", profile, err)
	}
	items, more, err := author.AuthorPage(context.Background(), "u1", 1)
	if err != nil || !more || len(items) != 1 || items[0].Author == nil || items[0].Author.ID != "u1" {
		t.Fatalf("items = %+v more=%v err=%v", items, more, err)
	}
}
