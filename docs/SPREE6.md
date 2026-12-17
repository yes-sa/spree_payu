# spree_payu na Spree 6.1 – notatka projektowa

Gałąź `spree-6`. Gem działa na `spree_core ~> 6.1` + `spree_api ~> 6.1` (bez `spree_admin`,
`spree_frontend`, `deface`, `spree_auth_devise`). Testy: dummy app Spree 6.1.1 na Postgresie
(`spree6_payu_test`), `bundle exec rake test_app && bundle exec rspec`.

Decyzja właściciela **D4**: zostaje dzisiejszy przepływ – najpierw powstaje zamówienie, potem klient
płaci w PayU, a powiadomienie PayU (notifyUrl) potwierdza płatność. Zwroty/anulowania działają jak dziś
(atrapy, PayU nie jest wołane).

## 1. Jak dzisiejszy przepływ mapuje się na Spree 6

Spree 6 nie ma maszyny stanów checkoutu. Koszyk (`Spree::Cart`) i zamówienie (`Spree::Order`) to dwa
modele; koszyk kończy workflow `Spree::Carts::Complete` (PREPARE w transakcji z blokadą →
`process_payments` **poza transakcją** → FINALIZE). Bramki z sesją płatności (Stripe, Adyen) płacą przed
złożeniem zamówienia; to sprzeczne z D4, więc PayU jest metodą **bezpośrednią** (jak Check / COD):

| Spree 5 (dziś) | Spree 6 (gem) |
|---|---|
| Klient wybiera PayU/BLIK/raty/PayPo w kasie (Rails views + Deface) | Next.js: `GET /api/v3/store/carts/:id` → `payment_methods`, potem `POST /api/v3/store/carts/:id/payments {payment_method_id}` |
| `confirm` → `complete`; `after_create :create_payu_token` (Verona: odroczone do po commicie) | `POST /api/v3/store/carts/:id/complete` → `Carts::Complete` → `Payments::Process` woła `Gateway::Payu#authorize` (metoda ma `resolved_capture_method = 'manual'`) poza transakcją → `SpreePayu::RegisterPayment` → `POST /api/v2_1/orders` w PayU |
| Płatność `checkout/pending`, zamówienie `complete`, `payment_state = balance_due` | Płatność `pending`, zamówienie `placed`, `payment_status = authorized` (Spree 6 liczy `pending` jako pokrycie). **Zamówienie nie jest opłacone** dopóki płatność nie jest `completed` |
| Redirect na `payment_url` z metafieldu | Next.js: `POST /api/v3/store/orders/:order_id/payu_payment` → `{redirect_url}` (rejestruje w PayU, jeśli przy składaniu PayU było niedostępne) |
| PayU POST `/gateway/payu/comeback/:gateway_id/:order_id` (+ `payu_installment`, `paypo`) | **Te same ścieżki** (`Spree::PayuNotificationsController`, `ActionController::API`, bez CSRF/sesji) – każde już zarejestrowane zamówienie PayU ma je w notifyUrl. Dodatkowo generyczny endpoint Spree `POST /api/v3/webhooks/payments/:payment_method_id` (`Gateway::Payu#parse_webhook_event`: zły podpis → 401, poprawny → `SpreePayu::ProcessNotificationJob`, 200) |
| Powrót klienta (continueUrl) → `checkout#complete` + `SyncPaymentStatus` | Next.js na stronie powrotu woła `POST /api/v3/store/orders/:order_id/payu_payment/sync` |
| „Zapłać ponownie” (`orders#retry_payment`), mail z linkiem | `POST /api/v3/store/orders/:order_id/payu_payment/retry` → nowa płatność PayU + `redirect_url` (poprzednie `checkout/pending` → `invalid`, jak dziś) |
| `ExpireUnpaidPayuOrdersJob` (Sidekiq) | `SpreePayu::ExpireUnpaidOrdersJob` (ActiveJob) / `rake spree_payu:expire_unpaid_orders[ttl_hours]` |

### Statusy PayU → Spree 6 (`Gateway::Payu#verify_transaction`)

Body powiadomienia nie jest zaufane: status, kwota i waluta są pobierane z PayU
(`GET /api/v2_1/orders/:id`, `SpreePayu::FetchOrder`).

| PayU | Spree 6 |
|---|---|
| `COMPLETED` | kwota płatności wyrównana do kwoty z PayU (jak w 5.x), `payment.confirm!(captured: true, capture_reference: payu_order_id)` → płatność `completed`, zdarzenia `payment.paid`, `order.paid`; potem `SpreePayu::OrderRefresh` (`refresh_payment_total!` + `update_statuses!`) → `payment_status = paid` |
| `CANCELED` | `payment.void!` → `void`; zamówienie zostaje nieopłacone (retry możliwy) |
| `WAITING_FOR_CONFIRMATION` | `POST /api/v2_1/orders/:id/captures` (auto-przechwycenie, jak dziś) |
| `PENDING` | bez zmian (200) |
| inny (np. `NEW`) | bez zmian, odpowiedź 422 – jak w 5.x |

Odpowiedzi notifyUrl (bez zmian względem Verony): brak `orderId` / nieznana płatność → 422; zły podpis
`OpenPayU-Signature` (MD5/SHA-256 z drugim kluczem; brak klucza = odrzucenie) → 401; duplikat (płatność
już nie `checkout/pending`) → 200 bez zmian; PayU niedostępne → 503 (PayU ponowi); błąd zastosowania → 422.

### Payload do PayU – bez zmian

`register_order_payload(order, payment, gateway_id)` ma te same klucze i kolejność co 5.x (przypięte
testem `spec/models/spree/gateway/payu_spec.rb` – dokładny JSON, nagłówki, body OAuth):
`customerIp, merchantPosId, description, currencyCode, totalAmount, products, continueUrl, notifyUrl,
extOrderId ("<order.number>|<payment.number>"), buyer{…, delivery{…}}, payMethods{payMethod{type,value,amount}}`.
Różnica danych (nie kodu): w Spree 6 numer płatności jest pochodną numeru zamówienia (`R123-P1`), więc
`extOrderId` wygląda `R123|R123-P1`. URL bazowe: `SpreePayu.configure { |c| c.return_base_url = ->(pm) {…};
c.notify_base_url = ->(pm) {…} }`, fallback na preferencje `return_url` / `return_status_url`.

BLIK / raty / PayPo: bez nowego kodu – osobne metody płatności z preferencjami `payu_pay_methods_type`
/ `payu_pay_methods_value` (`PBL`/`blik`, `PBL`/`ai`, `PBL`/`dpp`); `Gateway::PayuInstallment`
i `Gateway::Paypo` to nadal puste podklasy.

## 2. Gdzie są dane PayU płatności

| Dane | 5.x | 6.1 |
|---|---|---|
| ID zamówienia PayU | metafield `payu.token` (starsze: `public_metadata['token']`) | `payment.response_code` **i** `payment.metadata['payu']['token']` |
| Link do płatności | `payu.payment_url` | `metadata['payu']['payment_url']` |
| Metoda użyta w PayU (BLIK, mTransfer…) | `payu.pay_method` | `metadata['payu']['pay_method']` (`MethodMapperService`, bez zmian) |
| Rozliczenie (order_id/currency/amount) | `private_metadata` | `metadata` (najwyższy poziom; Spree scalił kolumny) |

Custom fields na `Spree::Payment` są w 6.1 przestarzałe (usunięcie w 6.6), dlatego metadata.
Dane historyczne: `rake spree_payu:metadata:backfill` przenosi custom fields `payu.*` (po migracji Spree
z metafieldów) i stare klucze z najwyższego poziomu metadata do `metadata['payu']` + ustawia
`response_code`; jest idempotentny i drukuje tylko liczniki. Do czasu backfillu wyszukiwanie po tokenie
(`Spree::Payment.find_by_payu_token`) ma fallback na custom field i stare klucze, a znalezioną płatność
od razu przenosi (`PayuPayment#adopt_legacy_custom_fields!`) – późne powiadomienia do starych zamówień
działają.

Sekrety: `payu_client_secret` i `payu_second_key` są preferencjami `:password` → w Spree 6
`secret_preferences` (szyfrowane Active Record Encryption; task upgrade Spree je przenosi).

## 3. Store API dla Next.js

Wszystkie z nagłówkiem `X-Spree-Api-Key: pk_…`; właściciel zamówienia po JWT
(`Authorization: Bearer`) albo gość po `X-Spree-Token: <token koszyka/zamówienia>`. Cudze zamówienie → 404.
`:order_id` = prefixed id zamówienia (`or_…`) **albo** koszyka (`cart_…`), z którego powstało.

| Metoda | Ścieżka | Kiedy | Odpowiedź |
|---|---|---|---|
| core | `GET /api/v3/store/carts/:id` | lista metod płatności (`payment_methods`) – PayU/BLIK/raty/PayPo widoczne wg reguł dostępności | |
| core | `POST /api/v3/store/carts/:id/payments` `{payment_method_id}` | wybór PayU (bez sesji) | 201; 422 `payment_method_unavailable` gdy metoda niedostępna dla dostawy/kwoty |
| core | `POST /api/v3/store/carts/:id/complete` | złożenie zamówienia (rejestracja w PayU w trakcie) | zamówienie |
| gem | `GET /api/v3/store/orders/:order_id/payu_payment` | stan płatności | `{order_id, order_number, payment_status, awaiting_payment, retry_available, payment:{id, number, status, payment_method_id, payu_order_id, pay_method, redirect_url}}` |
| gem | `POST /api/v3/store/orders/:order_id/payu_payment` | zaraz po złożeniu: dokąd przekierować | jw. + `redirect_url`; 422 `payu_no_awaiting_payment` / `payu_payment_redirect_missing` |
| gem | `POST /api/v3/store/orders/:order_id/payu_payment/sync` | strona powrotu z PayU (continueUrl) | jw. po synchronizacji statusu z PayU |
| gem | `POST /api/v3/store/orders/:order_id/payu_payment/retry` | „Zapłać ponownie” / link z maila | jw. + `redirect_url`; 422 `payu_unavailable` (np. opłacone/anulowane) / `payu_error` |

## 4. Dostępność metod płatności

`SpreePayu::PaymentMethodDecorator#available_for_order?` (prepend na `Spree::PaymentMethod`, jak dziś):
`super` (np. pokrycie kredytem sklepowym) && nie `<= min_payment_amount` && nie `>= max_payment_amount`
&& wszystkie wybrane metody dostawy na liście `delivery_method_ids` (brak listy / brak wybranej dostawy
→ niedostępna). Spree 6 stosuje to i w liście metod koszyka, i przy walidacji płatności.
`payment_method_type` i `image_url` są w `public_preferences` metody (Store API), sekrety nie. Natywne
`Spree::PaymentMethodRule` (min/max kwoty) to możliwy następny krok – świadomie nie teraz, żeby nie
zmieniać danych konfiguracyjnych w tej samej migracji.

## 5. Panel

Spree 6 nie ma `spree_admin` z Deface. Gem nie dostarcza widoków. Admin API (`/api/v3/admin/…/payments`)
zwraca `response_code` (ID PayU) i `metadata` (`payu.payment_url`, `payu.pay_method`), więc:
**TODO: wtyczka dashboardu** – na stronie zamówienia pokazać metodę PayU, ID PayU i „kopiuj link do
płatności” (dziś: overrides `add_pay_method_for_payu_payments`, `add_payment_link_to_admin_order`,
`payments_helper_decorator`). Formularz metody płatności dashboard generuje z preferencji.

Płatność PayU dodana przez obsługę do złożonego zamówienia (Admin API) rejestruje się w PayU po zapisie
(`after_commit`), jak 5.x `after_create`.

## 6. Czego gem świadomie nie robi (D4)

`credit`, `cancel`, `void`, `capture` nie wołają PayU (zwracają sukces) – zwrot w Spree nie oddaje
pieniędzy w PayU, tak jak dziś. Realne `/refunds` to osobna decyzja.
