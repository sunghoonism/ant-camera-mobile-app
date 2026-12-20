import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';


class CategoryManagement {
  // 카테고리 관리 다이얼로그 표시
  static void showCategoryManagementDialog(
    BuildContext context,
    List<String> tags,
    String? selectedTag,
    String? photoSavePath,
    Function(List<String>) onTagsChanged,
    Function(String?) onSelectedTagChanged,
    Future<String> Function() getDefaultPhotoPath,
  ) {
    // 현재 태그 목록의 복사본을 만듦
    List<String> tempTags = List.from(tags);
    // 이전 태그 이름과 변경된 태그 이름을 매핑하기 위한 맵 생성
    Map<String, String> renamedTags = {};
    String? currentSelectedTag = selectedTag;
    
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Manage Folder Categories'),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ReorderableListView(
                        shrinkWrap: true,
                        children: tempTags.asMap().entries.map((entry) {
                          int index = entry.key;
                          String tag = entry.value;
                          return ListTile(
                            key: Key('$index'),
                            title: GestureDetector(
                              onTap: () {
                                // 카테고리명 수정을 위한 다이얼로그 표시
                                TextEditingController editController = TextEditingController(text: tag);
                                showDialog(
                                  context: context,
                                  builder: (BuildContext context) {
                                    return AlertDialog(
                                      title: const Text('Edit Category Name'),
                                      content: TextField(
                                        controller: editController,
                                        decoration: const InputDecoration(hintText: 'Enter new name'),
                                        autofocus: true,
                                      ),
                                      actions: <Widget>[
                                        TextButton(
                                          child: const Text('Cancel'),
                                          onPressed: () {
                                            Navigator.pop(context);
                                          },
                                        ),
                                        TextButton(
                                          child: const Text('Save'),
                                          onPressed: () {
                                            if (editController.text.isNotEmpty) {
                                              final String oldName = tempTags[index];
                                              final String newName = editController.text;
                                              
                                              setDialogState(() {
                                                tempTags[index] = newName;
                                                // 태그 이름이 변경되면 매핑에 추가
                                                if (oldName != newName) {
                                                  renamedTags[oldName] = newName;
                                                  
                                                  // 현재 선택된 태그가 이름이 변경된 태그인 경우 선택된 태그도 업데이트
                                                  if (currentSelectedTag == oldName) {
                                                    currentSelectedTag = newName;
                                                  }
                                                }
                                              });
                                              Navigator.pop(context);
                                            }
                                          },
                                        ),
                                      ],
                                    );
                                  },
                                );
                              },
                              child: Text(tag),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.delete, color: Colors.red),
                                  onPressed: () async {
                                    final confirmed = await _confirmDeleteCategory(
                                      context,
                                      tag,
                                      photoSavePath,
                                      getDefaultPhotoPath,
                                    );
                                    if (!confirmed) return;
                                    setDialogState(() {
                                      tempTags.removeAt(index);
                                      // 삭제한 카테고리가 선택돼 있었다면 다른 카테고리로 변경
                                      if (currentSelectedTag == tag) {
                                        currentSelectedTag = tempTags.contains('etc')
                                            ? 'etc'
                                            : (tempTags.isNotEmpty ? tempTags.first : null);
                                      }
                                    });
                                  },
                                ),
                                const Icon(Icons.drag_handle),
                              ],
                            ),
                          );
                        }).toList(),
                        // onReorderItem 은 newIndex 가 이미 보정되어 전달된다.
                        onReorderItem: (oldIndex, newIndex) {
                          setDialogState(() {
                            final item = tempTags.removeAt(oldIndex);
                            tempTags.insert(newIndex, item);
                          });
                        },
                      ),
                    ),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Add New Category'),
                      onPressed: () {
                        TextEditingController newCategoryController = TextEditingController();
                        showDialog(
                          context: context,
                          builder: (BuildContext context) {
                            return AlertDialog(
                              title: const Text('Add New Category'),
                              content: TextField(
                                controller: newCategoryController,
                                decoration: const InputDecoration(hintText: 'Enter category name'),
                                autofocus: true,
                              ),
                              actions: <Widget>[
                                TextButton(
                                  child: const Text('Cancel'),
                                  onPressed: () {
                                    Navigator.pop(context);
                                  },
                                ),
                                TextButton(
                                  child: const Text('Add'),
                                  onPressed: () {
                                    if (newCategoryController.text.isNotEmpty) {
                                      setDialogState(() {
                                        tempTags.add(newCategoryController.text);
                                      });
                                      Navigator.pop(context);
                                    }
                                  },
                                ),
                              ],
                            );
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  child: const Text('Cancel'),
                  onPressed: () {
                    Navigator.pop(context);
                  },
                ),
                TextButton(
                  child: const Text('Save'),
                  onPressed: () async {
                    // 폴더 이름 변경 처리
                    if (renamedTags.isNotEmpty) {
                      // 로딩 다이얼로그 표시
                      showDialog(
                        context: context,
                        barrierDismissible: false,
                        builder: (BuildContext context) {
                          return const Dialog(
                            child: Padding(
                              padding: EdgeInsets.all(20.0),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(),
                                  SizedBox(height: 20),
                                  Text('Category name change in progress...'),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                      
                      // 폴더 이름 변경 작업 수행
                      await _renameFolders(renamedTags, photoSavePath, getDefaultPhotoPath);
                      
                      // 로딩 다이얼로그 닫기
                      if (context.mounted) {
                        Navigator.of(context).pop();
                      }
                    }
                    
                    // 변경된 태그 목록 저장
                    onTagsChanged(tempTags);
                    await _saveTags(tempTags);
                    
                    // 선택된 태그 반영 (삭제로 선택이 바뀐 경우 포함)
                    onSelectedTagChanged(currentSelectedTag);
                    await _saveSelectedTag(currentSelectedTag);
                    
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Category updated.'), duration: Duration(seconds: 2)),
                      );
                      Navigator.pop(context);
                    }
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  // 카테고리 삭제 확인. 폴더와 사진은 기기에 그대로 남는다는 것을 알려준다.
  static Future<bool> _confirmDeleteCategory(
    BuildContext context,
    String tag,
    String? photoSavePath,
    Future<String> Function() getDefaultPhotoPath,
  ) async {
    final String baseSavePath = photoSavePath ?? await getDefaultPhotoPath();
    final Directory dir = Directory('$baseSavePath/$tag');
    int photoCount = 0;
    try {
      if (await dir.exists()) {
        photoCount = await dir.list().where((e) => e is File).length;
      }
    } catch (e) {
      print('폴더 확인 실패: $e');
    }
    if (!context.mounted) return false;

    final String message = photoCount > 0
        ? 'The [$tag] category will be removed from the list.\n\n'
            'Its folder and $photoCount photo(s) will NOT be deleted and stay on your device:\n${dir.path}'
        : 'The [$tag] category will be removed from the list.\n\n'
            'Any existing folder will stay on your device.';

    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Category?'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  // 같은 이름의 파일이 있으면 "이름 (1).jpg" 형태로 겹치지 않는 경로를 만든다.
  static Future<File> _uniqueFile(String dirPath, String fileName) async {
    File candidate = File('$dirPath/$fileName');
    final int dot = fileName.lastIndexOf('.');
    final String name = dot > 0 ? fileName.substring(0, dot) : fileName;
    final String ext = dot > 0 ? fileName.substring(dot) : '';
    int i = 1;
    while (await candidate.exists()) {
      candidate = File('$dirPath/$name ($i)$ext');
      i++;
    }
    return candidate;
  }

  // 폴더 이름 변경 처리 함수
  static Future<void> _renameFolders(
    Map<String, String> renamedTags,
    String? photoSavePath,
    Future<String> Function() getDefaultPhotoPath,
  ) async {
    // photoSavePath가 있으면 그것을 사용, 없으면 기본 경로 사용
    final String baseSavePath = photoSavePath ?? await getDefaultPhotoPath();

    for (final entry in renamedTags.entries) {
      final String oldPath = '$baseSavePath/${entry.key}';
      final String newPath = '$baseSavePath/${entry.value}';
      
      final Directory oldDirectory = Directory(oldPath);
      
      try {
        if (!await oldDirectory.exists()) {
          print('기존 폴더가 존재하지 않음: $oldPath');
          continue;
        }

        final Directory newDirectory = Directory(newPath);
        if (!await newDirectory.exists()) {
          // 대상 폴더가 없으면 폴더 자체를 이름 변경 (가장 안전하고 빠름)
          try {
            await oldDirectory.rename(newPath);
            print('폴더 이름 변경 성공: $oldPath -> $newPath');
            continue;
          } catch (e) {
            print('폴더 rename 실패, 파일 단위 이동으로 진행: $e');
            await newDirectory.create(recursive: true);
          }
        }

        // 파일을 하나씩 옮긴다. 이름이 겹치면 번호를 붙여 덮어쓰지 않는다.
        final List<FileSystemEntity> entities = await oldDirectory.list().toList();
        for (final entity in entities) {
          if (entity is File) {
            final String fileName = entity.uri.pathSegments.last;
            final File target = await _uniqueFile(newPath, fileName);
            await entity.copy(target.path);
            await entity.delete();
          }
        }

        // 옮기지 않은 것(하위 폴더 등)이 남아 있으면 이전 폴더를 지우지 않는다.
        if (await oldDirectory.list().isEmpty) {
          await oldDirectory.delete();
          print('폴더 병합 완료: $oldPath -> $newPath');
        } else {
          print('이전 폴더에 남은 항목이 있어 삭제하지 않음: $oldPath');
        }
      } catch (e) {
        print('폴더 이름 변경 중 오류 발생: $e');
      }
    }
  }

  // 태그를 SharedPreferences에 저장
  static Future<void> _saveTags(List<String> tags) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('tags', tags);
  }

  // 선택된 태그 저장
  static Future<void> _saveSelectedTag(String? tag) async {
    final prefs = await SharedPreferences.getInstance();
    if (tag == null) {
      await prefs.remove('selectedTag');
    } else {
      await prefs.setString('selectedTag', tag);
    }
  }
}
