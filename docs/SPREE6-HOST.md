# Zmiany w aplikacji Verona (host) po przejściu na spree_payu dla Spree 6.1

Stan odniesienia: `verona-spree` (Spree 5.x, gem `spree_payu` z `develop`). Projekt gemu:
`docs/SPREE6.md`. Ścieżki niżej są względem katalogu aplikacji.

## 1. Gemfile i konfiguracja

```ruby
gem 'spree_payu', github: 'yes-sa/spree_payu', branch: 'spree-6'
```

Nowy initializer `config/initializers/spree_payu.rb` (zastępuje `Verona::Payu::CheckoutBaseUrl`):

```ruby
SpreePayu.configure do |config|
  # continueUrl – baza sklepu Next.js; notifyUrl – baza backendu Spree (publicznie osiągalna dla PayU)
  config.return_base_url = ->(_payment_method) { AppConfig.payu_return_url }
  config.notify_base_url = ->(_payment_method) { AppConfig.payu_return_status_url }
end
```

Puste wartości → fallback na preferencje metody `return_url` / `return_status_url` (jak dziś).

## 2. Kod Verony do usunięcia (przeniesiony do gemu)

| Plik hosta | Zastępuje go w gemie |
|---|---|
| `app/controllers/verona/spree/gateway/payu_controller_decorator.rb` | `Spree::PayuNotificationsController` + `SpreePayu::ProcessNotification` (te same odpowiedzi 401/200/503/422, te same ścieżki comeback) |
| `app/services/verona/payu/notification_signature.rb` | `SpreePayu::NotificationSignature` |
| `app/services/verona/payu/fetch_order.rb` | `SpreePayu::FetchOrder` |
| `app/services/verona/payu/register_payment.rb` | `SpreePayu::RegisterPayment` |
| `app/services/verona/payu/sync_payment_status.rb` | `SpreePayu::SyncPaymentStatus` |
| `app/services/verona/payu/deferred_registration.rb` | `SpreePayu::DeferredRegistration` |
| `app/services/verona/payu/checkout_base_url.rb` | `SpreePayu.configure` (pkt 1) |
| `app/services/verona/checkout/gateway_redirect.rb` | `SpreePayu::GatewayRedirect` |
| `app/services/verona/orders/retry_payment.rb` | `SpreePayu::RetryPayment` + `POST …/payu_payment/retry` |
| `app/services/verona/orders/cancel_unpaid.rb` | `SpreePayu::CancelUnpaid` (`Spree.order_cancel_workflow`, `notify_customer: true`) |
| `app/sidekiq/expire_unpaid_payu_orders_job.rb`, `lib/tasks/payu.rake` | `SpreePayu::ExpireUnpaidOrdersJob` (ActiveJob, argument `ttl_hours`), `rake spree_payu:expire_unpaid_orders[ttl_hours]` |
| `app/models/verona/spree/payment_decorator.rb#create_payu_token` | rejestracja w `Gateway::Payu#authorize` (checkout) i `after_commit` (płatność dodana do złożonego zamówienia); hook `create_payu_token` nie istnieje |
| `app/models/verona/spree/payment_method_decorator.rb` (`available_for_order?`, `available_for_shipment_method?`, preferencje `payment_method_type`, `delivery_method_ids`, `image_url`) | `SpreePayu::PaymentMethodDecorator` (ta sama semantyka: lista dostaw jako zbiór, brak listy = niedostępna, min/max) |
| `app/controllers/verona/spree/checkout_controller_decorator.rb` (PayU: `reauthenticate_after_external_payment` → sync), `app/services/verona/checkout/{checkout_payment,complete_confirm_order,locked_state_change}.rb` | checkout w Spree 6 to Store API + `Carts::Complete`; synchronizacja po powrocie: `POST …/payu_payment/sync` |
| `app/controllers/verona/spree/orders_controller_decorator.rb#retry_payment` + trasa | `POST /api/v3/store/orders/:id/payu_payment/retry` |
| `app/overrides/add_payment_link_to_admin_order.rb`, `app/helpers/verona/spree/admin/payments_helper_decorator.rb` | brak Deface – patrz pkt 6 (wtyczka dashboardu) |
| `app/overrides/add_payu_widget.rb` | Next.js (pkt 5) |
| `ApplicationController#http_basic_authenticate` – wyjątek `/gateway/payu/comeback/` | niepotrzebny: kontroler powiadomień dziedziczy z `ActionController::API` (dotyczy też `payu_installment`/`paypo`, których dzisiejszy wyjątek nie obejmował) |

## 3. Kod Verony do zostawienia / dostosowania

- **`app/models/verona/spree/gateway/payu_decorator.rb`** – zostaje (gem nie zmienił sygnatury
  `register_order_payload(order, payment, gateway_id)`), z poprawkami:
  - `totalAmount` i `payMethods.payMethod.amount` = `payment.amount` (kwota po kredycie sklepowym; w Spree 6
    płatność zawsze ma kwotę, fallback `order_total_after_store_credit` usunąć);
  - `continueUrl` → strona powrotu w Next.js, np. `"#{return_base}/checkout/#{order.token}/complete"` lub
    `/orders/#{order.number}` (gem domyślnie: `"#{return_base_url}/orders/#{order.number}"`);
  - `notifyUrl` – usunąć nadpisanie (gem buduje identyczny z `notify_base_url`);
  - `checkout_return_*_base_url` → `SpreePayu.config.resolve_return_base_url(self)`.
- **`app/models/spree/payment_method/payment_on_delivery.rb`** i `PaymentDecorator#process!` (COD) – COD
  zostaje w hoście. W Spree 6: metoda bez sesji (`session_required? false`, `source_required? false`),
  a „complete + SendOrderJob” przenieść do subskrybenta zdarzenia `order.placed`/`payment.paid`.
- **`SendOrderJob`** – dziś wyzwalany z `OrderUpdaterDecorator#update` po każdej zmianie; warunek
  `order.payment_state == 'paid'` → w Spree 6 `order.payment_status == 'paid'` (`state == 'canceled'` →
  `status == 'canceled'`). Gem po `COMPLETED` publikuje (przez Spree) `payment.paid` i `order.paid` – to
  właściwe miejsce na `SendOrderJob.perform_async(order.id)`; po anulowaniu – `order.canceled`.
- **`app/services/verona/checkout/payment_method_type.rb`**, `ensure_checkout_methods.rb` (BLIK_DEFINITION,
  kopiowanie poświadczeń PayU) – zostają; zapis poświadczeń przez `preferred_payu_client_secret=` działa
  (sekrety lądują w `secret_preferences`). `preferred_return_url`/`preferred_return_status_url` można
  zostawić jako fallback.
- **`config/initializers/spree_sti_fix.rb`** – lista klas PayU bez zmian (gem dodatkowo rejestruje je
  w `Rails.application.config.spree.payment_methods`).
- **`OrderMailer#payment_link_email`** – `@order.payments.last&.payu&.payment_url` działa (API
  `payment.payu` zachowane). Scope `Spree::Order.incomplete` → w Spree 6 zamówienie zawsze jest złożone:
  `Spree::Order.complete.where.not(status: 'canceled')`. Jeśli maile idą przez szablony Liquid/Spree 6 –
  udostępnić `metadata['payu']['payment_url']`.

## 4. Dane i wdrożenie (kolejność)

1. Migracje Spree 6 (w tym `ConsolidateMetadataColumns` i przemianowanie metafields → custom fields).
2. Task upgrade Spree przenoszący preferencje `:password` do `secret_preferences` (wymaga
   `config.active_record.encryption`).
3. `bin/rails spree_payu:metadata:backfill` – kopiuje `payu.*` (custom fields) i stare klucze
   z `public_metadata` do `metadata['payu']`, ustawia `response_code` = ID PayU. Idempotentny, drukuje
   tylko liczniki. Do czasu uruchomienia gem i tak znajduje stare płatności (fallback), ale custom fields
   na `Spree::Payment` są przestarzałe i znikną w Spree 6.6 – po backfillu fallback przestaje być potrzebny.
4. Harmonogram: `SpreePayu::ExpireUnpaidOrdersJob.perform_later(AppConfig.payu_unpaid_order_ttl_hours)`
   co godzinę (Sidekiq-cron / `config/recurring.yml`), zamiast `ExpireUnpaidPayuOrdersJob`.
5. Routing/proxy: `POST /gateway/payu/comeback/*`, `/gateway/payu_installment/comeback/*`,
   `/gateway/paypo/comeback/*` muszą trafiać do backendu Spree (nie do Next.js) – zamówienia PayU
   zarejestrowane przed migracją mają te notifyUrl na stałe. Opcjonalnie: `/api/v3/webhooks/payments/:pm_id`.

## 5. Sklep Next.js

1. Kasa: metody z `GET /api/v3/store/carts/:id` (`payment_methods`; BLIK/raty/PayPo to osobne metody,
   ikona i grupa w kasie z `public_preferences.payment_method_type` / `public_preferences.image_url` –
   gem dodaje te dwie preferencje do `public_preference_keys`; sekrety nie są wystawiane).
2. Wybór: `POST /api/v3/store/carts/:id/payments {payment_method_id}` (422 `payment_method_unavailable`
   gdy dostawa/kwota nie pozwala).
3. Złożenie: `POST /api/v3/store/carts/:id/complete`.
4. Przekierowanie: `POST /api/v3/store/orders/:cart_or_order_id/payu_payment` → `redirect_url` →
   `window.location`. Gdy 422 `payu_payment_redirect_missing` – pokazać zamówienie z przyciskiem „Zapłać”.
5. Strona powrotu (continueUrl): `POST …/payu_payment/sync`, potem `payment_status`/`awaiting_payment`.
6. Konto / zamówienie: „Zapłać ponownie” gdy `retry_available` → `POST …/payu_payment/retry` →
   `redirect_url`. Ta sama strona obsługuje link z maila.
7. Widżet rat PayU na karcie produktu (`static.payu.com/res/v2/widget-mini-installments.js`, POS id,
   klucz widżetu, zakres cen z ustawień sklepu) – komponent Next.js (dziś `add_payu_widget.rb`,
   `payu_installments_controller.js`).

## 6. Panel (dashboard Spree 6)

**TODO wtyczka dashboardu** (dziś Deface + helper): przy płatności PayU pokazać metodę użytą w PayU
(`metadata.payu.pay_method`), ID zamówienia PayU (`response_code`) i przycisk „kopiuj link do płatności”
(`metadata.payu.payment_url`) dla płatności `checkout/pending`. Dane są w Admin API
(`/api/v3/admin/orders/:id/payments` → `metadata`, `response_code`). Formularz konfiguracji metody
(client id, POS, sekrety, tryb testowy, min/max, `delivery_method_ids`) dashboard generuje z preferencji.

## 7. Bez zmian zachowania (D4) – do świadomości

- Zwrot / anulowanie / void w Spree nie wołają PayU (zwrot pieniędzy ręcznie w panelu PayU).
- Zamówienie z płatnością PayU jest „złożone, nieopłacone” do potwierdzenia PayU. W Spree 6 ma
  `payment_status = authorized` (dziś `balance_due`) – raporty/filtry po stanie płatności dostosować.
- Mapowanie powodu anulowania nieopłaconych (`note: 'Unpaid gateway order'`) – jeśli Verona wymaga
  konkretnego powodu w Spree 6 (`cancellation reason`), ustawić go w `SpreePayu::CancelUnpaid`.
