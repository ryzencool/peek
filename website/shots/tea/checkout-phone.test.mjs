import { open } from "./tea.mjs";

const shop = await open("phone", { until: 7.4 });
await shop.until("优惠");

shop.expect("¥162");
shop.close();
