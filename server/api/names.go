package api

import (
	"strings"
	"unicode"
)

const nameLimit = 12

// Not a full list on purpose: friends see each other's names, strangers do not,
// and players can report the rest. Matched inside words, so nothing here may be
// part of an ordinary one.
var rude = []string{"nigger", "nigga", "faggot", "hitler", "pedophile", "paedophile", "kike", "whore", "bitch", "fuck", "cunt",
	"madarchod", "behenchod", "bhenchod", "chutiya", "chutia", "bhosdi"}

var lookalikes = strings.NewReplacer("0", "o", "1", "i", "3", "e", "4", "a", "5", "s", "7", "t", "@", "a", "$", "s", "!", "i")

// CleanName tidies a name. An empty answer means it cannot be used.
func CleanName(want string) string {
	name := []rune(strings.Join(strings.Fields(strings.ToLower(want)), " "))
	if len(name) < 2 || len(name) > nameLimit {
		return ""
	}
	letters := 0
	for _, r := range name {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			letters++
		} else if !unicode.IsMark(r) && !strings.ContainsRune(" -_.'", r) {
			return ""
		}
	}
	if letters == 0 {
		return ""
	}
	plain := lookalikes.Replace(string(name)) + " "
	tight := strings.Map(func(r rune) rune {
		if unicode.IsLetter(r) {
			return r
		}
		return -1
	}, plain)
	for _, word := range rude {
		if strings.Contains(plain, word) || strings.Contains(tight, word) {
			return ""
		}
	}
	return string(name)
}
