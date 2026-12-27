# 오픈소스 결정 기록

## 2026-12-27 앱 화면 다시 만들기 (상세·홈·저장함)

- 후보
  - [tactile-ui](https://github.com/YunhuPark/tactile-ui): MIT, 직접 만든 Flutter 템플릿, 외부 패키지 0개, 마지막 커밋 2026-12-26
  - [nathansdev/flutter_food_delivery_ui_kit](https://github.com/nathansdev/flutter_food_delivery_ui_kit): Apache-2.0, 별 38개, 마지막 커밋 2023-11
  - [imtusharrai/foodordering_flutterapp](https://github.com/imtusharrai/foodordering_flutterapp): MIT, 별 33개, 마지막 커밋 2026-04
  - 직접 구현
- 채택: tactile-ui 의 `filter_chips`(저장함 거르기)를 더하고, 이미 쓰던 `hero_card`(카드 → 상세 전환, 눌림)를 새 카드에도 씀. 화면 배치는 직접 구현.
  이유: Flutter 버전과 `material_ui` 를 그대로 맞춰 쓸 수 있고, 파일 하나씩 가져와 의존성이 늘지 않는다.
- 버린 후보와 이유: 음식 배달 UI 키트 두 개는 장바구니·주문 화면이 중심이라 릴스 저장 앱과 맞는 부분이 적고, 하나는 3년 동안 멈춰 있다. 코드는 가져오지 않았다.
- 라이선스 주의: tactile-ui 의 라이선스 파일은 `app/lib/tactile/LICENSE` 에 둔다.
- 적용 후 확인: 앱 테스트 36개, 서버 테스트 59개 통과. 더는 쓰지 않는 `gooey_segmented` 는 뺐다.
