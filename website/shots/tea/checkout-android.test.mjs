import { open } from "./tea.mjs";

const shop = await open("droid", { night: true });
await shop.until("已下单");

shop.expect("¥162");
shop.close();
