# EarnedIt catalog reference

`catalog_blocks.json` holds 13 of the 14 language catalogs extracted verbatim from
`Achievements.dll` (the original release binary). Array order and language:

0 pt-BR, 1 en, 2 es, 3 fr, 4 de, 5 it, 6 pl, 7 ko, 8 zh-CN, 9 zh-TW, 10 ja,
11 pt-PT, 12 tr.

Each block is 54 entries: { id, name, desc }. Entry id 1..54 in the same order as
the English README feature list.

Russian is stored in the DLL as one concatenated string pool (no delimiters) at
character offset ~1934843, so it is not in the JSON. Provide a Russian catalog by
translating the English entries.

The English UI strings from the DLL are:
Achievements / All achievements / Achievement unlocked
Other languages seen in the DLL pool (achievement, all, unlocked):
es Logros / Todos los logros / Logro desbloqueado
fr Succes / Tous les succes / Succes deverrouille
de Erfolge / Alle Erfolge / Erfolg freigeschaltet
it Obiettivi / Tutti gli obiettivi / Obiettivo sbloccato
pl Osiagniecia / Wszystkie osiagniecia / Odblokowano osiagniecie
ko 도전 과제 / 모든 도전 과제 / 도전 과제 달성
zh-CN 成就 / 所有成就 / 成就已解锁
zh-TW 成就 / 所有成就 / 成就已解鎖
ja 実績 / すべての実績 / 実績を解除しました
pt-BR/pt-PT Conquistas / Todas as conquistas / Conquista desbloqueada
tr Basarimlar / Tum basarimlar / Basarim acildi
ru Достижения / Все достижения / Достижение разблокировано
