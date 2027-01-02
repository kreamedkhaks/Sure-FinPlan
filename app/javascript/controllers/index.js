import { lazyLoadControllersFrom } from "@hotwired/stimulus-loading";
import Dialog from "controllers/DS/dialog_controller";
import Menu from "controllers/DS/menu_controller";
import Popover from "controllers/DS/popover_controller";
import Tabs from "controllers/DS/tabs_controller";
import AppLayout from "controllers/app_layout_controller";
import { application } from "controllers/application";
import AutoSubmitForm from "controllers/auto_submit_form_controller";
import ConfirmDialog from "controllers/confirm_dialog_controller";
import FormDropdown from "controllers/form_dropdown_controller";
import Hotkey from "controllers/hotkey_controller";
import ListFilter from "controllers/list_filter_controller";
import PersistedDisclosure from "controllers/persisted_disclosure_controller";
import PreserveScroll from "controllers/preserve_scroll_controller";
import PrivacyMode from "controllers/privacy_mode_controller";
import RulesFilter from "controllers/rules_filter_controller";
import Select from "controllers/select_controller";
import SidebarResize from "controllers/sidebar_resize_controller";
import Theme from "controllers/theme_controller";
import Viewport from "controllers/viewport_controller";
import WebauthnAuthentication from "controllers/webauthn_authentication_controller";

// Register shared controls before Turbo visits, confirmations and sign-in, and
// dropdowns before a first click that would otherwise do nothing.
application.register("app-layout", AppLayout);
application.register("auto-submit-form", AutoSubmitForm);
application.register("confirm-dialog", ConfirmDialog);
application.register("DS--dialog", Dialog);
application.register("DS--menu", Menu);
application.register("DS--popover", Popover);
application.register("DS--tabs", Tabs);
application.register("form-dropdown", FormDropdown);
application.register("hotkey", Hotkey);
application.register("list-filter", ListFilter);
application.register("preserve-scroll", PreserveScroll);
application.register("privacy-mode", PrivacyMode);
application.register("select", Select);
application.register("sidebar-resize", SidebarResize);
application.register("theme", Theme);
application.register("viewport", Viewport);
application.register("webauthn-authentication", WebauthnAuthentication);

// Native details can toggle before a dynamic import finishes restoring folds.
application.register("persisted-disclosure", PersistedDisclosure);
application.register("rules-filter", RulesFilter);

lazyLoadControllersFrom("controllers", application);
