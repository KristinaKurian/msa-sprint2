# Задание 3. GraphQL Federation

Apollo Gateway объединяет три подграфа:

| Подграф | Источник |
|---|---|
| Booking | gRPC Booking Service |
| Hotel | REST монолита; DataLoader |
| PromoCode | REST монолита; проверка и переопределение скидки |


## Проверки

- ACL_ALLOW и ACL_DENY подтверждены скриншотами и логами.
- HOTEL_BATCH count=3: два отеля, повтор одного ID и отсутствующий ID обработаны в одной пакетной загрузке трёх уникальных ключей.
- PROMO_OVERRIDE: проверено переопределение скидки; TESTCODE1 возвращает 10.
- Интеграционный тест завершён с PASS.
