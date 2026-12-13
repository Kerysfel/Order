package io.github.kerysfel.poryadok;

import android.app.*;
import android.content.*;
import org.json.*;

public final class Reminders extends BroadcastReceiver {
    private static final String CHANNEL = "tasks";
    private static final String FIRE = "io.github.kerysfel.poryadok.REMIND";
    private static final int FLAGS = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT;

    static boolean plan(Context context,String data) {
        AlarmManager alarms = context.getSystemService(AlarmManager.class);
        SharedPreferences prefs = context.getSharedPreferences(CHANNEL,Context.MODE_PRIVATE);
        try {
            JSONArray items = new JSONArray(data);
            int previous = new JSONArray(prefs.getString("queue","[]")).length();
            for (int i=0; i<Math.max(items.length(),previous); i++) {
                Intent intent = new Intent(context,Reminders.class).setAction(FIRE).putExtra("index",i);
                PendingIntent token = PendingIntent.getBroadcast(context,i,intent,FLAGS);
                alarms.cancel(token);
                if (i>=items.length()) continue;
                long at = items.getJSONObject(i).getLong("at");
                if (at>System.currentTimeMillis()) alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,at,token);
            }
            prefs.edit().putString("queue",data).apply();
            return true;
        } catch (JSONException | SecurityException e) { return false; }
    }

    @Override public void onReceive(Context context,Intent intent) {
        String data = context.getSharedPreferences(CHANNEL,Context.MODE_PRIVATE).getString("queue","[]");
        if (!FIRE.equals(intent.getAction())) {
            plan(context,data);
            return;
        }
        NotificationManager center = context.getSystemService(NotificationManager.class);
        if (!center.areNotificationsEnabled()) return;
        center.createNotificationChannel(new NotificationChannel(CHANNEL,"Задачи",NotificationManager.IMPORTANCE_HIGH));
        try {
            JSONObject item = new JSONArray(data).getJSONObject(intent.getIntExtra("index",-1));
            if (item.getLong("at") > System.currentTimeMillis()+1000) return;
            PendingIntent show = PendingIntent.getActivity(context,0,new Intent(context,Planner.class),FLAGS);
            center.notify(item.getString("id"),1,new Notification.Builder(context,CHANNEL)
                .setContentTitle(item.getString("title")).setContentText("Напоминание о задаче")
                .setSmallIcon(R.drawable.bell).setAutoCancel(true).setContentIntent(show).build());
        } catch (JSONException | SecurityException ignored) { }
    }
}
